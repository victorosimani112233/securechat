import AVFoundation
import CryptoKit
import Flutter
import CallKit
import Contacts
import UIKit
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {
  func testLauncherActionsUseOnlyPublicDestinations() throws {
    let shortcuts = try XCTUnwrap(
      Bundle.main.object(forInfoDictionaryKey: "UIApplicationShortcutItems") as? [[String: Any]]
    )
    XCTAssertEqual(shortcuts.compactMap { $0["UIApplicationShortcutItemType"] as? String },
                   ["com.elcim.chat", "com.elcim.notes", "com.elcim.calls"])
    for shortcut in shortcuts {
      XCTAssertNil(shortcut["UIApplicationShortcutItemUserInfo"])
    }
  }

  func testIconBadgeReconcilesColdAlertsWithLocalMessagesAndMissedCalls() {
    var badge = IconBadgeState()
    badge.reconcile(owner: "a", count: 1, known: [], asOf: 100_000_000)
    badge.receive(owner: "a", receipt: "msg", now: 101)
    badge.receive(owner: "a", receipt: "msg", now: 102)
    XCTAssertEqual(badge.count, 2)
    badge.reconcile(owner: "a", count: 2, known: ["msg"], asOf: 103_000_000)
    XCTAssertEqual(badge.count, 2)
    badge.reconcile(owner: "a", count: 1, known: ["msg"], asOf: 104_000_000)
    badge.receive(owner: "a", receipt: "msg", now: 105)
    badge.reconcile(owner: "a", count: 2, known: ["msg"], asOf: 103_000_000)
    XCTAssertEqual(badge.count, 1)
    badge.reconcile(owner: "b", count: 0, known: [], asOf: 106_000_000)
    badge.receive(owner: "a", receipt: "late", now: 107)
    XCTAssertEqual(badge.count, 0)
  }


  @MainActor
  func testChatCoverKeepsTheOriginalSurfaceAndLastRouteOwnsItsRemoval() throws {
    let owner = UIViewController()
    let cover = ChatCaptureCover()
    XCTAssertFalse(cover.acquire(on: owner))
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.rootViewController = owner
    window.isHidden = false
    defer { window.isHidden = true }
    window.layoutIfNeeded()
    let surface = try XCTUnwrap(owner.viewIfLoaded)
    let button = UIButton(frame: surface.bounds)
    surface.addSubview(button)
    XCTAssertTrue(cover.acquire(on: owner))
    XCTAssertTrue(cover.acquire(on: owner))
    XCTAssertTrue(owner.view === surface)
    let overlay = try XCTUnwrap(owner.children.first?.view)
    XCTAssertEqual(owner.children.count, 1)
    XCTAssertEqual(overlay.frame, surface.bounds)
    XCTAssertTrue(surface.hitTest(CGPoint(x: 20, y: 20), with: nil) === button)
    cover.release()
    XCTAssertTrue(cover.isInstalled)
    cover.release()
    XCTAssertFalse(cover.isInstalled)
    XCTAssertTrue(owner.children.isEmpty)
    XCTAssertNil(overlay.superview)
  }

  @MainActor
  func testApplicationCoverStaysAfterLastSensitiveRouteCloses() throws {
    let owner = UIViewController()
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.rootViewController = owner
    window.isHidden = false
    defer { window.isHidden = true }
    window.layoutIfNeeded()
    let cover = ChatCaptureCover()
    cover.protectApplication(on: owner)
    cover.protectApplication(on: owner)
    XCTAssertTrue(cover.acquire(on: owner))
    cover.release()
    XCTAssertTrue(cover.isInstalled)
    XCTAssertEqual(owner.children.count, 1)
    XCTAssertFalse(try XCTUnwrap(owner.children.first?.view).isUserInteractionEnabled)
  }

  func testBroadcastRequiresFreshRequestAndDoesNotReusePreviousCall() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    XCTAssertNil(BroadcastSession.pending(in: root))
    let first = BroadcastSession(root: root)
    try first.requestStart()
    let handler = try XCTUnwrap(BroadcastSession.pending(in: root))
    XCTAssertEqual(handler.id, first.id)
    try handler.publish(.accepted)
    XCTAssertNil(BroadcastSession.pending(in: root))
    XCTAssertFalse(handler.socketReady)
    try first.markSocketReady()
    XCTAssertTrue(handler.socketReady)
    try handler.publish(.live)
    XCTAssertTrue(first.hasHeartbeat)
    let next = BroadcastSession(root: root)
    try next.requestStart()
    XCTAssertFalse(handler.isCurrent)
    XCTAssertFalse(handler.socketReady)
    XCTAssertThrowsError(try handler.publish(.ended))
    first.revoke()
    XCTAssertEqual(BroadcastSession.pending(in: root)?.id, next.id)
    next.revoke()
    XCTAssertNil(BroadcastSession.pending(in: root))
  }

  func testProximityFollowsVoiceAudioRouteAndEndsWithCall() {
    var receiver = true
    var transitions: [Bool] = []
    let proximity = SecureChatProximityController(
      setMonitoring: { transitions.append($0) }, isReceiver: { receiver }
    )
    let call = UUID()
    proximity.start(call, hasVideo: false)
    XCTAssertTrue(transitions.isEmpty)
    proximity.setAudioActive(true)
    proximity.refresh()
    receiver = false
    proximity.refresh()
    receiver = true
    proximity.refresh()
    proximity.end(call)
    proximity.reset()
    XCTAssertEqual(transitions, [true, false, true, false])
  }

  func testVideoAndInactiveAudioNeverEnableProximity() {
    var transitions: [Bool] = []
    let proximity = SecureChatProximityController(
      setMonitoring: { transitions.append($0) }, isReceiver: { true }
    )
    let video = UUID()
    proximity.start(video, hasVideo: true)
    proximity.setAudioActive(true)
    XCTAssertTrue(transitions.isEmpty)
    proximity.end(video)
    proximity.start(UUID(), hasVideo: false)
    proximity.setAudioActive(false)
    XCTAssertEqual(transitions, [true, false])
  }

  func testContactsFetchIncludesFormatterDescriptorAndPhoneNumbers() {
    let formatterKeys = CNContactFormatter.descriptorForRequiredKeys(for: .fullName)
    XCTAssertTrue(SecureChatContactsAccess.keysToFetch.contains { $0.isEqual(formatterKeys) })
    XCTAssertTrue(SecureChatContactsAccess.keysToFetch.contains {
      $0.isEqual(CNContactPhoneNumbersKey as CNKeyDescriptor)
    })
  }

  func testContactsPermissionSupportsLimitedAccessWithoutBroadeningIt() {
    XCTAssertTrue(SecureChatContactsAccess.isReadable(.authorized))
    XCTAssertFalse(SecureChatContactsAccess.isReadable(.denied))
    XCTAssertFalse(SecureChatContactsAccess.isReadable(.restricted))
    XCTAssertFalse(SecureChatContactsAccess.isReadable(.notDetermined))
    if #available(iOS 18.0, *) {
      XCTAssertTrue(SecureChatContactsAccess.isReadable(.limited))
    }
  }

  private var temporaryHome: URL!

  override func setUpWithError() throws {
    temporaryHome = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: temporaryHome, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    if let temporaryHome, FileManager.default.fileExists(atPath: temporaryHome.path) {
      try FileManager.default.removeItem(at: temporaryHome)
    }
    temporaryHome = nil
  }

  func testPrivateFilePolicyAllowsOnlyRetainedMediaAndRedactedDiagnostics() throws {
    let media = temporaryHome
      .appendingPathComponent("Library/Application Support/media/received_files/photo.jpg")
    let diagnostics = temporaryHome
      .appendingPathComponent("Library/Application Support/crash_logs/crash_1.json")
    let database = temporaryHome
      .appendingPathComponent("Library/Application Support/securechat.securejson")
    for file in [media, diagnostics, database] {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      try Data("fixture".utf8).write(to: file)
    }

    XCTAssertNotNil(SecureChatPrivateFilePolicy.validatedURL(path: media.path, homeURL: temporaryHome))
    XCTAssertNotNil(SecureChatPrivateFilePolicy.validatedURL(path: diagnostics.path, homeURL: temporaryHome))
    XCTAssertNil(SecureChatPrivateFilePolicy.validatedURL(path: database.path, homeURL: temporaryHome))
  }

  func testPrivateFilePolicyRejectsSymlinkEscape() throws {
    let mediaDirectory = temporaryHome
      .appendingPathComponent("Library/Application Support/media", isDirectory: true)
    let secret = temporaryHome
      .appendingPathComponent("Library/Application Support/session.securejson")
    let link = mediaDirectory.appendingPathComponent("shared.json")
    try FileManager.default.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
    try Data("secret".utf8).write(to: secret)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: secret)

    XCTAssertNil(SecureChatPrivateFilePolicy.validatedURL(path: link.path, homeURL: temporaryHome))
  }

  func testOutgoingCallKitCapabilityIsBundled() {
    let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
    XCTAssertTrue(modes?.contains("voip") == true)
    XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription"))
  }

  @MainActor
  func testRejectedOutgoingCallCanBeCleanedUpAndRetried() async {
    var transactions: [CXTransaction] = []
    let rejected = NSError(
      domain: CXErrorDomainRequestTransaction,
      code: CXErrorCodeRequestTransactionError.Code.unentitled.rawValue
    )
    let calls = SecureChatCallKitIntegration(requestTransaction: { transaction, completion in
      transactions.append(transaction)
      completion(transactions.count == 1 ? rejected : nil)
    })

    let error = await reportOutgoing(calls)
    XCTAssertEqual((error as NSError?)?.code, rejected.code)
    let cleanupError = await end(calls)
    XCTAssertNil(cleanupError)
    XCTAssertEqual(transactions.count, 1, "Rejected calls must not submit an end transaction")

    let retryError = await reportOutgoing(calls)
    XCTAssertNil(retryError)
    let first = transactions[0].actions[0] as! CXStartCallAction
    let retry = transactions[1].actions[0] as! CXStartCallAction
    XCTAssertNotEqual(first.callUUID, retry.callUUID)
    let endError = await end(calls)
    XCTAssertNil(endError)
    let endAction = transactions[2].actions[0] as! CXEndCallAction
    XCTAssertEqual(endAction.callUUID, retry.callUUID)
  }

  @MainActor
  func testInAppAnswerUsesAnswerTransactionAndPropagatesRejection() async {
    var transactions: [CXTransaction] = []
    let rejected = NSError(domain: "test.answer", code: 7)
    let calls = SecureChatCallKitIntegration(requestTransaction: { transaction, completion in
      transactions.append(transaction)
      completion(transaction.actions[0] is CXAnswerCallAction ? rejected : nil)
    })
    let startError = await reportOutgoing(calls)
    XCTAssertNil(startError)
    let error: Error? = await withCheckedContinuation { continuation in
      calls.answer(callId: "test-call") { continuation.resume(returning: $0) }
    }
    XCTAssertEqual((error as NSError?)?.domain, rejected.domain)
    XCTAssertTrue(transactions[1].actions[0] is CXAnswerCallAction)
    let first = transactions[0].actions[0] as! CXStartCallAction
    let answer = transactions[1].actions[0] as! CXAnswerCallAction
    XCTAssertEqual(first.callUUID, answer.callUUID)
  }

  @MainActor
  func testAnswerOfUnknownCallFailsWithoutTransaction() async {
    let calls = SecureChatCallKitIntegration(requestTransaction: { _, _ in
      XCTFail("Unknown call must not create a system transaction")
    })
    let error: Error? = await withCheckedContinuation { continuation in
      calls.answer(callId: "missing") { continuation.resume(returning: $0) }
    }
    XCTAssertNotNil(error)
  }

  @MainActor
  func testEndingAlreadyRemovedSystemCallIsIdempotent() async {
    var requests = 0
    let calls = SecureChatCallKitIntegration(requestTransaction: { transaction, completion in
      requests += 1
      completion(transaction.actions[0] is CXEndCallAction ? NSError(
        domain: CXErrorDomainRequestTransaction,
        code: CXErrorCodeRequestTransactionError.Code.unknownCallUUID.rawValue
      ) : nil)
    })
    let startError = await reportOutgoing(calls)
    XCTAssertNil(startError)
    let endError = await end(calls)
    XCTAssertNil(endError)
    let repeatedEndError = await end(calls)
    XCTAssertNil(repeatedEndError)
    XCTAssertEqual(requests, 2)
  }

  @MainActor
  func testEndPreservesOtherNativeFailuresForDiagnosisAndRetry() async {
    var endRequests = 0
    let failure = NSError(
      domain: "test.other.domain",
      code: CXErrorCodeRequestTransactionError.Code.unknownCallUUID.rawValue
    )
    let calls = SecureChatCallKitIntegration(requestTransaction: { transaction, completion in
      if transaction.actions[0] is CXEndCallAction {
        endRequests += 1
        completion(endRequests == 1 ? failure : nil)
      } else {
        completion(nil)
      }
    })
    let startError = await reportOutgoing(calls)
    XCTAssertNil(startError)
    let firstEndError = await end(calls)
    XCTAssertEqual((firstEndError as NSError?)?.domain, failure.domain)
    let retryError = await end(calls)
    XCTAssertNil(retryError)
    XCTAssertEqual(endRequests, 2)
  }

  func testReadReferenceAuthenticatesTheExactDelivery() throws {
    let key = SymmetricKey(size: .bits256)
    let tokenA = Data(repeating: 0, count: 32)
    let tokenB = Data(repeating: 1, count: 32)
    let first = try XCTUnwrap(AES.GCM.seal(tokenA, using: key).combined).base64EncodedString()
    let second = try XCTUnwrap(AES.GCM.seal(tokenB, using: key).combined).base64EncodedString()
    let read = try XCTUnwrap(SecureChatPushHintKeyStore.openReadReference(first, using: key))
    XCTAssertEqual(read, String(repeating: "A", count: 43))
    XCTAssertNotEqual(SecureChatPushHintKeyStore.openReadReference(second, using: key), read)
    XCTAssertNil(SecureChatPushHintKeyStore.openReadReference(first, using: SymmetricKey(size: .bits256)))
    XCTAssertNil(SecureChatPushHintKeyStore.openReadReference(nil, using: key))
  }

  func testSoundChoicesForAuthenticatedSenderGroupAndMention() {
    let policy = SoundPolicy(global: "bell", peers: ["K9gGyX8OAK8aH8Myj6djqSaXI8jbj6xPk69x2xhtbpA=": "tap"],
                             groups: ["gnGh2w9vJ1yyabdCR0M2FT3A1tTeOzgTy3za1mfJS3Q=": "mute/flow"],
                             key: Data(base64Encoded: "JmQZfKslXnzvCGPnkk7/JBv2K43WUjXS1XONH66BVY4=")!)
    XCTAssertEqual(policy.sound(for: "AAECAwQFBgcICQoLwXZmQFG7KKxKIVdz3yOp8t2I/3unOeSE1KRQ0t0Q172kFDLVmNn6YinNEnjy+5P5XJN8NHrZxfKfbQA/nKZbigzcCVQgo30eH++xmaQzo2C905TOIzE2oMrW0FFl+Jvqr4gjirnSsnwdI9yn7PLtCg=="), "silent")
    XCTAssertEqual(policy.sound(for: "AQECAwQFBgcICQoLhEPg2Kz37bUGShxDWi7BdUrVvUi5p0Ah6mSx4/4kMYOkkzVdsIQPa/92a4gxznCbK35Na4/i8EVXBi5BT+QmgXLxs22ISLAVTwVO4pqxflqddlEbGen6h860hT0mVkOHWrEWQ6TZhVF77oGAbmpddQ=="), "flow")
    XCTAssertEqual(policy.sound(for: "AgECAwQFBgcICQoLTU34k8Ea0cc1MlOR54PkQiCOBajA6uzcTk+ILIeW1Vfo8J8B9guPiAdM9zgYYNjucN+xs6k2b2vM7zfIpztTU8/g8M6Ia90oTRyqBpzhQUsturRVw7Tvv6Ojjiv7Gw4Rhi1ya5j853it2yxtA7CRIg=="), "tap")
    XCTAssertEqual(policy.sound(for: "AwECAwQFBgcICQoLR7Mrq0GR88L/A08zkVkS29K3qR7FyuhV3UKE2PjxNpDFsc0OslGdVRZ48jwmar5Jm7COhqdM9Pvx4PaQ5b5wDhjhMTZQvrYqqwdKeQ6isJfN+A/BKlKtp4ZVsSk/g2gY0TuhW7OJJfBMxC/LZ/g/Pg=="), "silent")
    XCTAssertEqual(policy.sound(for: "invalid"), "silent")
    XCTAssertEqual(SoundPolicy(global: "bell", peers: [:], groups: [:], key: policy.key).sound(for: nil), "bell")

    let blockedPolicy = SoundPolicy(
      global: "bell",
      peers: ["K9gGyX8OAK8aH8Myj6djqSaXI8jbj6xPk69x2xhtbpA=": "tap"],
      groups: [:],
      blockedPeers: ["K9gGyX8OAK8aH8Myj6djqSaXI8jbj6xPk69x2xhtbpA="],
      key: policy.key
    )
    XCTAssertEqual(
      blockedPolicy.decision(for: "AgECAwQFBgcICQoLTU34k8Ea0cc1MlOR54PkQiCOBajA6uzcTk+ILIeW1Vfo8J8B9guPiAdM9zgYYNjucN+xs6k2b2vM7zfIpztTU8/g8M6Ia90oTRyqBpzhQUsturRVw7Tvv6Ojjiv7Gw4Rhi1ya5j853it2yxtA7CRIg=="),
      AlertDecision(sound: "silent", suppress: true)
    )
    XCTAssertEqual(blockedPolicy.decision(for: nil), AlertDecision(sound: "silent", suppress: false))


  }

  func testAlertReceiptRingBufferSanitizesAndBoundsEntries() {
    var receipts: [AlertExtensionReceipt] = []
    for index in 0..<(SoundPolicy.maxAlertReceipts + 4) {
      let event = index == 0 ? "not-valid-event-id" : String(format: "event_%016d", index)
      receipts = SoundPolicy.appendAlertReceipt(
        to: receipts,
        event: event,
        choice: index.isMultiple(of: 2) ? "silent" : "bell",
        timestamp: 1_700_000_000 + index
      )
    }
    XCTAssertEqual(receipts.count, SoundPolicy.maxAlertReceipts)
    XCTAssertEqual(receipts.first?.event, "event_0000000000000004")
    XCTAssertEqual(receipts.first?.audible, false)
    XCTAssertEqual(receipts.last?.audible, true)
    XCTAssertEqual(SoundPolicy.sanitizedAlertEvent("bad/value"), "untagged")
  }

  @MainActor
  func testColdAnswerReachesDartOnceWhenARealOfferArrivesLate() async throws {
    let recorder = IncomingCallRecorder()
    let calls = recorder.makeCalls()
    let ref = "offer-" + String(repeating: "a", count: 64)
    calls.reportIncoming(callId: ref, peerName: "Generic", hasVideo: false, fromPush: true) { XCTAssertNil($0) }
    recorder.requests[0].complete(nil)
    await drainCallKitCallbacks()
    let provider = CXProvider(configuration: CXProviderConfiguration(localizedName: "Test"))
    let answer = CXAnswerCallAction(call: recorder.requests[0].uuid)
    calls.provider(provider, perform: answer)
    var actions: [String] = []
    let handler: (String, String) -> Void = { actions.append("\($0):\($1)") }
    calls.onAction = handler
    calls.onAction = handler
    XCTAssertEqual(actions, ["answer:\(ref)"])
    calls.provider(provider, timedOutPerforming: CXAnswerCallAction(call: answer.callUUID))

    // The previous app timer ended this call eight seconds after the tap.
    try await Task.sleep(nanoseconds: 8_500_000_000)
    XCTAssertFalse(answer.isComplete)
    calls.reportIncoming(callId: ref, peerName: "Test caller", hasVideo: false) { XCTAssertNil($0) }
    calls.settleAnswer(callId: ref, connected: true)
    calls.provider(provider, timedOutPerforming: answer)
    XCTAssertTrue(answer.isComplete)
    XCTAssertTrue(recorder.ends.isEmpty)
    XCTAssertEqual(actions, ["answer:\(ref)"])
  }

  @MainActor
  func testExpiredColdAnswerCannotBeReplayedWhenDartStarts() async {
    let recorder = IncomingCallRecorder()
    let calls = recorder.makeCalls()
    let ref = "offer-" + String(repeating: "b", count: 64)
    calls.reportIncoming(callId: ref, peerName: "Generic", hasVideo: false, fromPush: true) { XCTAssertNil($0) }
    recorder.requests[0].complete(nil)
    await drainCallKitCallbacks()
    let provider = CXProvider(configuration: CXProviderConfiguration(localizedName: "Test"))
    let answer = CXAnswerCallAction(call: recorder.requests[0].uuid)
    calls.provider(provider, perform: answer)
    calls.provider(provider, timedOutPerforming: answer)
    XCTAssertEqual(recorder.ends.map { $0.1 }, [.failed])
    var actions: [String] = []
    calls.onAction = { actions.append("\($0):\($1)") }
    XCTAssertTrue(actions.isEmpty)
    calls.reportIncoming(callId: ref, peerName: "Late offer", hasVideo: false) { XCTAssertNil($0) }
    XCTAssertEqual(actions, ["end:\(ref)"])
    XCTAssertEqual(recorder.requests.count, 1)
  }

  @MainActor
  func testMissedCallEndsTheReportedUUIDAsUnanswered() async {
    let recorder = IncomingCallRecorder()
    let calls = recorder.makeCalls()
    calls.reportIncoming(callId: "missed", peerName: "Osman", hasVideo: false) { XCTAssertNil($0) }
    recorder.requests[0].complete(nil)
    await drainCallKitCallbacks()
    calls.end(callId: "missed", missed: true) { XCTAssertNil($0) }
    XCTAssertEqual(recorder.ends.map { $0.0 }, [recorder.requests[0].uuid])
    XCTAssertEqual(recorder.ends.map { $0.1 }, [.unanswered])
  }

  @MainActor
  func testSystemTimeoutEndsThePendingCallOnDartOnce() async {
    let recorder = IncomingCallRecorder()
    let calls = recorder.makeCalls()
    let ref = "offer-" + String(repeating: "c", count: 64)
    var actions: [String] = []
    calls.onAction = { actions.append("\($0):\($1)") }
    calls.reportIncoming(callId: ref, peerName: "Generic", hasVideo: false, fromPush: true) { XCTAssertNil($0) }
    recorder.requests[0].complete(nil)
    await drainCallKitCallbacks()
    let provider = CXProvider(configuration: CXProviderConfiguration(localizedName: "Test"))
    let answer = CXAnswerCallAction(call: recorder.requests[0].uuid)
    calls.provider(provider, perform: answer)
    calls.provider(provider, timedOutPerforming: answer)
    calls.provider(provider, timedOutPerforming: answer)
    calls.settleAnswer(callId: ref, connected: true)
    XCTAssertEqual(actions, ["answer:\(ref)", "end:\(ref)"])
    XCTAssertEqual(recorder.ends.map { $0.1 }, [.failed])
  }

  @MainActor
  func testEndingFirstScopedCallCannotDismissOrRejectSecond() async {
    let recorder = IncomingCallRecorder()
    let calls = recorder.makeCalls()
    let first = "offer-" + String(repeating: "a", count: 64)
    let second = "offer-" + String(repeating: "b", count: 64)
    var actions: [String] = []
    calls.onAction = { action, callId in actions.append("\(action):\(callId)") }
    calls.reportIncoming(callId: first, peerName: "Generic", hasVideo: false, fromPush: true) { XCTAssertNil($0) }
    recorder.requests[0].complete(nil)
    await drainCallKitCallbacks()
    calls.dismissPendingPushCall(first)
    calls.reportIncoming(callId: second, peerName: "Generic", hasVideo: false, fromPush: true) { XCTAssertNil($0) }
    calls.dismissPendingPushCall(first)
    calls.reportIncoming(callId: second, peerName: "Osman", hasVideo: false) { XCTAssertNil($0) }
    XCTAssertEqual(recorder.requests.count, 2)
    let uuid = recorder.requests[1].uuid
    XCTAssertNotEqual(uuid, recorder.requests[0].uuid)
    recorder.requests[1].complete(nil)
    await drainCallKitCallbacks()
    XCTAssertEqual(recorder.updates.last?.1.localizedCallerName, "Osman")
    calls.reportIncoming(callId: first, peerName: "Generic", hasVideo: false, fromPush: true) { XCTAssertNil($0) }
    XCTAssertEqual(recorder.requests.count, 3)
    XCTAssertEqual(recorder.requests[2].uuid, recorder.requests[0].uuid)
    recorder.requests[2].complete(nil)
    await drainCallKitCallbacks()
    XCTAssertFalse(recorder.ends.contains { $0.0 == uuid })
    let provider = CXProvider(configuration: CXProviderConfiguration(localizedName: "Test"))
    calls.provider(provider, perform: CXAnswerCallAction(call: uuid))
    XCTAssertEqual(actions, ["answer:\(second)"])
  }

  @MainActor
  func testPushReportInFlightIsTakenOverBeforeCallKitCompletes() async {
    let recorder = IncomingCallRecorder()
    let calls = recorder.makeCalls()
    var completions = 0
    calls.reportIncoming(callId: "push", peerName: "Elçim aramasi", hasVideo: false, fromPush: true) {
      XCTAssertNil($0); completions += 1
    }
    calls.reportIncoming(callId: "dart", peerName: "Osman", hasVideo: true) {
      XCTAssertNil($0); completions += 1
    }
    XCTAssertEqual(recorder.requests.count, 1)
    XCTAssertEqual(completions, 0, "Wait for CallKit before completing either report")
    let uuid = recorder.requests[0].uuid

    // Native decisions must already target the Dart session while reporting.
    var actions: [String] = []
    calls.onAction = { action, callId in actions.append("\(action):\(callId)") }
    let provider = CXProvider(configuration: CXProviderConfiguration(localizedName: "Test"))
    let answer = CXAnswerCallAction(call: uuid)
    calls.provider(provider, perform: answer)
    XCTAssertEqual(actions, ["answer:dart"])
    calls.settleAnswer(callId: "dart", connected: true)
    XCTAssertTrue(answer.isComplete)

    recorder.requests[0].complete(nil)
    await drainCallKitCallbacks()
    XCTAssertEqual(completions, 2)
    XCTAssertEqual(recorder.updates.last?.1.localizedCallerName, "Osman")
    XCTAssertEqual(recorder.updates.last?.1.hasVideo, true)
    calls.provider(provider, perform: CXEndCallAction(call: uuid))
    XCTAssertEqual(actions.last, "end:dart")
  }

  @MainActor
  func testDartReportInFlightAbsorbsPushWithoutLosingIdentity() async {
    let recorder = IncomingCallRecorder()
    let calls = recorder.makeCalls()
    var completions = 0
    calls.reportIncoming(callId: "dart", peerName: "Osman", hasVideo: true) {
      XCTAssertNil($0); completions += 1
    }
    calls.reportIncoming(callId: "push", peerName: "Elçim aramasi", hasVideo: false, fromPush: true) {
      XCTAssertNil($0); completions += 1
    }
    // PKPushRegistry, `didReceiveIncomingPushWith` geri dondugunde
    // `reportNewIncomingCall` bayragini arar ve bulamazsa uygulamayi
    // OLDURUR (Apple DTS). Ucustaki bir rapora katilmak bayragi kurmuyor,
    // bu yuzden push ayni UUID ile YENIDEN bildirilir.
    XCTAssertEqual(recorder.requests.count, 2)
    XCTAssertEqual(recorder.requests[0].uuid, recorder.requests[1].uuid)
    XCTAssertEqual(
      recorder.requests[1].update.localizedCallerName,
      "Osman",
      "A generic push must not overwrite resolved identity"
    )
    XCTAssertEqual(completions, 0)
    recorder.requests[0].complete(nil)
    await drainCallKitCallbacks()
    XCTAssertEqual(completions, 2)
    XCTAssertEqual(recorder.requests[0].update.localizedCallerName, "Osman")
    XCTAssertTrue(recorder.requests[0].update.hasVideo)
    XCTAssertTrue(recorder.updates.isEmpty, "A generic push must not overwrite resolved identity")
  }

  @MainActor
  func testLatePushReportsSameUUIDAndPreservesKnownCaller() async {
    let recorder = IncomingCallRecorder()
    let calls = recorder.makeCalls()
    calls.reportIncoming(callId: "dart", peerName: "Osman", hasVideo: true) { XCTAssertNil($0) }
    recorder.requests[0].complete(nil)
    await drainCallKitCallbacks()
    var pushCompletions = 0
    calls.reportIncoming(callId: "late-push", peerName: "Elçim aramasi", hasVideo: false, fromPush: true) {
      XCTAssertNil($0); pushCompletions += 1
    }
    XCTAssertEqual(recorder.requests.count, 2)
    XCTAssertEqual(recorder.requests[0].uuid, recorder.requests[1].uuid)
    XCTAssertEqual(recorder.requests[1].update.localizedCallerName, "Osman")
    XCTAssertTrue(recorder.requests[1].update.hasVideo)
    recorder.requests[1].complete(NSError(
      domain: CXErrorDomainIncomingCall,
      code: CXErrorCodeIncomingCallError.Code.callUUIDAlreadyExists.rawValue
    ))
    await drainCallKitCallbacks()
    XCTAssertEqual(pushCompletions, 1)
    var target: String?
    calls.onAction = { _, callId in target = callId }
    let provider = CXProvider(configuration: CXProviderConfiguration(localizedName: "Test"))
    calls.provider(provider, perform: CXEndCallAction(call: recorder.requests[0].uuid))
    XCTAssertEqual(target, "dart", "Duplicate report rejection must not forget the ongoing call")
  }

  @MainActor
  func testFailedIncomingReportCompletesAllWaitersAndAllowsNextCall() async {
    let recorder = IncomingCallRecorder()
    let calls = recorder.makeCalls()
    let failure = NSError(domain: "test.incoming", code: 7)
    var failures = 0
    let completed: (Error?) -> Void = {
      XCTAssertEqual(($0 as NSError?)?.domain, failure.domain); failures += 1
    }
    calls.reportIncoming(callId: "push", peerName: "Generic", hasVideo: false,
                         fromPush: true, completion: completed)
    calls.reportIncoming(callId: "dart", peerName: "Osman", hasVideo: false, completion: completed)
    recorder.requests[0].complete(failure)
    await drainCallKitCallbacks()
    XCTAssertEqual(failures, 2)
    calls.reportIncoming(callId: "next-push", peerName: "Generic", hasVideo: false, fromPush: true) {
      XCTAssertNil($0)
    }
    XCTAssertEqual(recorder.requests.count, 2)
    XCTAssertNotEqual(recorder.requests[0].uuid, recorder.requests[1].uuid)
    recorder.requests[1].complete(nil)
    await drainCallKitCallbacks()
  }

  @MainActor
  func testEndDuringIncomingReportCannotResurrectCallOnLateSuccess() async {
    let recorder = IncomingCallRecorder()
    let calls = recorder.makeCalls()
    var completions = 0
    calls.reportIncoming(callId: "dart", peerName: "Osman", hasVideo: false) {
      XCTAssertNotNil($0); completions += 1
    }
    calls.end(callId: "dart") { XCTAssertNil($0) }
    XCTAssertEqual(completions, 1)
    XCTAssertTrue(recorder.ends.isEmpty, "End in CallKit after the pending report completes")
    calls.reportIncoming(callId: "next", peerName: "Next", hasVideo: false) { XCTAssertNil($0) }
    recorder.requests[0].complete(nil)
    await drainCallKitCallbacks()
    XCTAssertEqual(recorder.ends.map { $0.0 }, [recorder.requests[0].uuid])
    XCTAssertEqual(recorder.ends[0].1, .remoteEnded)
    XCTAssertEqual(completions, 1)
    recorder.requests[1].complete(nil)
    await drainCallKitCallbacks()
    var target: String?
    calls.onAction = { _, callId in target = callId }
    let provider = CXProvider(configuration: CXProviderConfiguration(localizedName: "Test"))
    calls.provider(provider, perform: CXEndCallAction(call: recorder.requests[1].uuid))
    XCTAssertEqual(target, "next")
  }

  @MainActor
  func testProviderResetFailsWaitersAndIgnoresLateIncomingCompletion() async {
    let recorder = IncomingCallRecorder()
    let calls = recorder.makeCalls()
    var failures = 0
    calls.reportIncoming(callId: "push", peerName: "Generic", hasVideo: false, fromPush: true) {
      XCTAssertNotNil($0); failures += 1
    }
    calls.reportIncoming(callId: "dart", peerName: "Osman", hasVideo: false) {
      XCTAssertNotNil($0); failures += 1
    }
    let provider = CXProvider(configuration: CXProviderConfiguration(localizedName: "Test"))
    calls.providerDidReset(provider)
    XCTAssertEqual(failures, 2)
    recorder.requests[0].complete(nil)
    await drainCallKitCallbacks()
    XCTAssertEqual(failures, 2)
    XCTAssertEqual(recorder.ends.count, 1)
    calls.reportIncoming(callId: "next", peerName: "Next", hasVideo: false, fromPush: true) {
      XCTAssertNil($0)
    }
    XCTAssertEqual(recorder.requests.count, 2)
    XCTAssertNotEqual(recorder.requests[0].uuid, recorder.requests[1].uuid)
    recorder.requests[1].complete(nil)
    await drainCallKitCallbacks()
  }

  func testCallTonePlayerDefersConnectedCueUntilAudioActivatesAndSkipsAfterStop() {
    var played: [(String, Int)] = []
    var stops = 0
    let player = SecureChatCallTonePlayer(
      playHandler: { resource, loops in
        played.append((resource, loops))
        return true
      },
      stopHandler: { stops += 1 }
    )

    // Connected cue before CallKit audio activation is deferred without failing.
    XCTAssertTrue(player.playCue("connected"))
    XCTAssertTrue(played.isEmpty)

    // If the call ends before activation, the deferred cue must be discarded.
    player.stop()
    XCTAssertEqual(stops, 1)
    player.setAudioActive(true)
    XCTAssertTrue(played.isEmpty)

    // Deactivate, request connected cue again, then activate -> plays once.
    player.setAudioActive(false)
    XCTAssertTrue(player.playCue("connected"))
    XCTAssertTrue(played.isEmpty)
    player.setAudioActive(true)
    XCTAssertEqual(played.count, 1)
    XCTAssertEqual(played[0].0, "elcim_call_connected")
    XCTAssertEqual(played[0].1, 0)

    // Ended cue after deactivation is skipped cleanly (returns true so Dart skips just_audio).
    player.setAudioActive(false)
    XCTAssertTrue(player.playCue("ended"))
    XCTAssertEqual(played.count, 1)

    // Even when active playback fails natively on iOS, keep handling it natively
    // instead of returning false and triggering Dart's just_audio fallback.
    let failing = SecureChatCallTonePlayer(
      playHandler: { _, _ in false },
      stopHandler: {}
    )
    failing.setAudioActive(true)
    XCTAssertTrue(failing.startRingback())
    XCTAssertTrue(failing.playCue("connected"))
    XCTAssertTrue(failing.playCue("ended"))
    XCTAssertFalse(failing.playCue("unknown"))
  }

  @MainActor
  func testCallKitAudioSyncBalancesActivationAcrossResetAndDeactivate() {
    var availabilityHistory: [(Bool, Bool)] = []
    var sessionEvents: [Bool] = []
    var nextSyncResult = true
    let calls = SecureChatCallKitIntegration(
      incomingReporter: { _, _, complete in complete(nil) },
      audioConfigurator: { true },
      audioSessionLifecycle: { active, _ in sessionEvents.append(active) },
      engineAvailabilitySetter: { input, output, done in
        availabilityHistory.append((input, output))
        done(nextSyncResult)
      },
      requestTransaction: { _, complete in complete(nil) }
    )

    var syncResult: Bool?
    calls.syncAudioEngineAvailability { syncResult = $0 }
    XCTAssertEqual(syncResult, true)
    XCTAssertEqual(availabilityHistory.count, 1)
    XCTAssertEqual(availabilityHistory[0].0, false)
    XCTAssertEqual(availabilityHistory[0].1, false)

    nextSyncResult = false
    calls.syncAudioEngineAvailability { syncResult = $0 }
    XCTAssertEqual(syncResult, false)
    nextSyncResult = true

    let provider = CXProvider(configuration: CXProviderConfiguration(localizedName: "Elçim"))
    let session = AVAudioSession.sharedInstance()

    // Deactivating before activation must not underflow WebRTC's activation count.
    calls.provider(provider, didDeactivate: session)
    XCTAssertTrue(sessionEvents.isEmpty)

    // Normal activate -> deactivate balances 1:1.
    calls.provider(provider, didActivate: session)
    XCTAssertTrue(calls.isAudioActive)
    XCTAssertEqual(sessionEvents, [true])
    XCTAssertEqual(availabilityHistory.last?.0, true)
    XCTAssertEqual(availabilityHistory.last?.1, true)

    calls.provider(provider, didDeactivate: session)
    XCTAssertFalse(calls.isAudioActive)
    XCTAssertEqual(sessionEvents, [true, false])
    XCTAssertEqual(availabilityHistory.last?.0, false)
    XCTAssertEqual(availabilityHistory.last?.1, false)

    // Reset alone during an active session must deactivate RTCAudioSession once.
    calls.provider(provider, didActivate: session)
    XCTAssertEqual(sessionEvents, [true, false, true])
    calls.providerDidReset(provider)
    XCTAssertFalse(calls.isAudioActive)
    XCTAssertEqual(sessionEvents, [true, false, true, false])
    XCTAssertEqual(availabilityHistory.last?.0, false)
    XCTAssertEqual(availabilityHistory.last?.1, false)

    // A late didDeactivate after providerDidReset must not deactivate a second time.
    calls.provider(provider, didDeactivate: session)
    XCTAssertEqual(sessionEvents, [true, false, true, false])
  }

  @MainActor
  private func drainCallKitCallbacks() async {
    await withCheckedContinuation { continuation in
      DispatchQueue.main.async { continuation.resume() }
    }
  }

  @MainActor
  private func reportOutgoing(_ calls: SecureChatCallKitIntegration) async -> Error? {
    await withCheckedContinuation { continuation in
      calls.reportOutgoing(callId: "test-call", peerName: "Private", hasVideo: false) { error in
        continuation.resume(returning: error)
      }
    }
  }

  @MainActor
  private func end(_ calls: SecureChatCallKitIntegration) async -> Error? {
    await withCheckedContinuation { continuation in
      calls.end(callId: "test-call") { error in
        continuation.resume(returning: error)
      }
    }
  }

}

@MainActor
private final class IncomingCallRecorder {
  struct Request {
    let uuid: UUID
    let update: CXCallUpdate
    let complete: (Error?) -> Void
  }
  var requests: [Request] = []
  var updates: [(UUID, CXCallUpdate)] = []
  var ends: [(UUID, CXCallEndedReason)] = []

  func makeCalls() -> SecureChatCallKitIntegration {
    SecureChatCallKitIntegration(
      incomingReporter: { uuid, update, complete in
        self.requests.append(Request(uuid: uuid, update: update, complete: complete))
      },
      callUpdater: { self.updates.append(($0, $1)) },
      callEndReporter: { self.ends.append(($0, $1)) },
      audioConfigurator: { true },
      audioSessionLifecycle: { _, _ in },
      engineAvailabilitySetter: { _, _, done in done(true) },
      requestTransaction: { _, _ in XCTFail("Unexpected CallKit transaction") }
    )
  }
}
