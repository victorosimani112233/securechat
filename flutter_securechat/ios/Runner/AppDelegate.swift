import Flutter
import CryptoKit
import AVFoundation
import Contacts
import ContactsUI
import CallKit
import PushKit
import Security
import UIKit
import workmanager_apple
import firebase_messaging
import LocalAuthentication
import MessageUI
import os
import SQLCipher
import UserNotifications
import WebRTC
import flutter_webrtc

enum SecureChatContactsAccess {
  static func isReadable(_ status: CNAuthorizationStatus) -> Bool {
    if status == .authorized { return true }
    if #available(iOS 18.0, *), status == .limited { return true }
    return false
  }

  static var keysToFetch: [CNKeyDescriptor] {
    // The formatter accesses more than givenName/familyName. Missing keys
    // raise an Objective-C exception, which Swift do/catch cannot handle.
    [CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
     CNContactPhoneNumbersKey as CNKeyDescriptor]
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let videoEffects = CallVideoEffects()
  private static let maintenanceTask = "com.securechat.app.background.maintenance"
  private static let senderKeyRotationTask = "com.securechat.app.background.sender-key-rotation"
  private let channelName = "com.securechat/native"
  private let videoThumbnailQueue: OperationQueue = {
    let queue = OperationQueue()
    queue.name = "com.securechat.video-thumbnails"
    queue.maxConcurrentOperationCount = 1
    queue.qualityOfService = .utility
    return queue
  }()
  private var privacyOverlay: UIView?
  private let screenBroadcast = ScreenBroadcastController()
  private let chatCaptureCover = ChatCaptureCover()
  private var privacyOverlayHooksInstalled = false
  private var documentController: UIDocumentInteractionController?
  private let callIntegration = SecureChatCallKitIntegration()
  private var nativeChannel: FlutterMethodChannel?
  private let callTones = SecureChatCallTonePlayer()
  /// PushKit kaydi guclu bir referansta tutulmali. Yerel degiskende
  /// birakilirsa serbest kalir ve cihaz tokeni HIC gelmez — kayit sessizce
  /// hic olusmaz.
  private var voipRegistry: PKPushRegistry?
  private var voipChannel: FlutterMethodChannel?
  /// Token motor hazir olmadan gelebilir. Kanal kurulana kadar beklemesi
  /// gerekir; yoksa ilk kurulumdan sonraki tek token olayi kaybolur ve
  /// kullanici bir daha hic cagri push'u almaz.
  private var pendingVoipToken: String?
  /// Dart dinleyicisini kurmadan gelen VoIP uyandirmalari.
  ///
  /// Uygulama OLDURULMUSKEN iOS onu push icin baslatiyor; `AppDelegate`
  /// kanali hemen kuruyor ama Dart tarafi handler'ini ancak uygulama
  /// konteyneri kurulduktan sonra bagliyor. Arada atilan `invokeMethod`
  /// aliciSIZ kalir ve SESSIZCE dusur: Dart uyanmaz, signaling'e
  /// baglanmaz, kuyruktaki teklif cozulmez, gercek arama hic raporlanmaz.
  /// Sonuc sahada "ad jenerik kaliyor, kabul edince karsi taraf calmaya
  /// devam ediyor" olarak gorunur. Jeton icin ayni sorun `getVoipPushToken`
  /// ile cozulmustu; uyandirma da ayni sekilde cekilebilir olmali.
  private var pendingVoipPushes: [[String: String]] = []
  /// Tampon sinirsiz buyumemeli; eskiyen uyandirmanin degeri de yok.
  private static let maxPendingVoipPushes = 8

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: Self.maintenanceTask,
      earliestBeginInSeconds: NSNumber(value: 15 * 60)
    )
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: Self.senderKeyRotationTask,
      earliestBeginInSeconds: NSNumber(value: 7 * 24 * 60 * 60)
    )
    WorkmanagerPlugin.registerLaunchHandlers()
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
      if let registrar = registry.registrar(forPlugin: "elcim_background_badges") {
        AppDelegate.installNotificationPolicy(on: registrar.messenger())
      }
    }
    FLTFirebaseMessagingPlugin.configureNotificationCenterDelegate()
    requestRemoteNotificationRegistration()
    callIntegration.onAudioActive = { [weak self] active in
      self?.callTones.setAudioActive(active)
    }
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(userDidTakeScreenshot),
      name: UIApplication.userDidTakeScreenshotNotification,
      object: nil
    )
    installPrivacyOverlayHooks()
    // Gomulu SQLCipher'i uygulama ikilisinde tutar.
    //
    // SQLCipher'a yalniz Dart FFI tarafindan basvuruluyor; Swift veya
    // Objective-C hicbir simgesine dokunmuyor. Bu cagri olmadan baglayici,
    // basvurulmayan statik kutuphaneyi atar ve uygulama iOS'un DUZ
    // SQLite'ina duser — o da `PRAGMA key`i sessizce yok sayip veritabanini
    // SIFRESIZ yazar. Dart tarafindaki `PRAGMA cipher_version` denetimi bu
    // durumu yakalayip depoyu hic acmaz; buradaki cagri sorunun en bastan
    // olusmamasi icin.
    SQLCipherRuntime.ensureLinked()
    // PushKit kaydi burada acilir: token olayini Flutter motorundan once
    // alabilmek gerekiyor, cunku uygulama bir VoIP push ile ayaga da
    // kalkabilir.
    let registry = PKPushRegistry(queue: .main)
    registry.delegate = self
    registry.desiredPushTypes = [.voIP]
    voipRegistry = registry
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private static func installNotificationPolicy(on messenger: FlutterBinaryMessenger) {
    let policyChannel = FlutterMethodChannel(name: "com.securechat/notification-policy", binaryMessenger: messenger)
    policyChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "setApplicationBadge":
        guard let args = call.arguments as? [String: Any], let count = args["count"] as? Int,
              let receipts = args["receipts"] as? [String], let asOf = args["asOf"] as? NSNumber else {
          result(FlutterError(code: "INVALID_BADGE", message: nil, details: nil))
          return
        }
        do {
          let known = Set(receipts.map(SoundPolicy.receiptDigest))
          let total = try SoundPolicy.updateBadge { state, _ in
            state.reconcile(owner: args["owner"] as? String, count: count, known: known, asOf: asOf.int64Value)
          }
          if #available(iOS 16, *) {
            UNUserNotificationCenter.current().setBadgeCount(total) { error in
              DispatchQueue.main.async {
                if error != nil { result(FlutterError(code: "BADGE_WRITE_FAILED", message: nil, details: nil)) }
                else { result(nil) }
              }
            }
          } else {
            UIApplication.shared.applicationIconBadgeNumber = total
            result(nil)
          }
        } catch { result(FlutterError(code: "BADGE_WRITE_FAILED", message: nil, details: nil)) }
        return
      case "readAlertReceipts":
        result(SoundPolicy.readAlertReceipts().map { [
          "event": $0.event,
          "audible": $0.audible,
          "timestamp": $0.timestamp,
        ] })
        return
      case "clearAlertReceipts":
        SoundPolicy.clearAlertReceipts()
        result(nil)
        return
      case "getDeliveredMessageTokens", "removeReadMessageAlerts":
        let listing = call.method == "getDeliveredMessageTokens"
        let readTokens = Set(call.arguments as? [String] ?? [])
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
          var tokens = Set<String>()
          var ids = [String]()
          if let key = SecureChatPushHintKeyStore.readAlertKey() {
            for item in delivered where item.request.trigger is UNPushNotificationTrigger {
              guard let token = SecureChatPushHintKeyStore.openReadReference(
                item.request.content.userInfo["er"], using: key
              ) else { continue }
              if listing {
                tokens.insert(token)
              } else if readTokens.contains(token) {
                ids.append(item.request.identifier)
              }
            }
          }
          if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
          let response: [String]? = listing ? Array(tokens) : nil
          DispatchQueue.main.async { result(response) }
        }
        return
      case "publishSoundPolicy":
        break
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
            let global = args["global"] as? String,
            let peers = args["peers"] as? [String: String],
            let groups = args["groups"] as? [String: String] else {
        result(FlutterMethodNotImplemented)
        return
      }
      let blockedPeers = args["blockedPeers"] as? [String] ?? []
      do {
        let encoded = try SecureChatPushHintKeyStore.getOrCreateEncoded()
        let base64 = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let raw = Data(base64Encoded: base64 + "="), raw.count == 32 else {
          throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecDecode))
        }
        let key = HMAC<SHA256>.authenticationCode(for: Data("elcim.notification-sound.v1".utf8), using: SymmetricKey(data: raw))
        try SoundPolicy(
          global: global,
          peers: peers,
          groups: groups,
          blockedPeers: blockedPeers,
          key: Data(key),
          badgeOwner: args["owner"] as? String,
          readReferenceKey: Data(HMAC<SHA256>.authenticationCode(
            for: Data("elcim.read-alert.v1".utf8), using: SymmetricKey(data: raw)))
        ).save()
        result(nil)
      } catch {
        result(FlutterError(code: "SOUND_POLICY_WRITE_FAILED", message: nil, details: nil))
      }
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let webRtcPlugin = FlutterWebRTCPlugin.sharedSingleton() {
      // Capture the main engine's plugin before any Workmanager background
      // isolate registers plugins and overwrites FlutterWebRTCPlugin.sharedSingleton().
      callIntegration.attachWebRtcPlugin(webRtcPlugin)
      videoEffects.plugin = webRtcPlugin
    }
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "native_bridge") else {
      assertionFailure("SecureChat native bridge registrar is unavailable")
      return
    }
    SceneDelegate.registerShortcuts(registrar.messenger())
    let share = FlutterMethodChannel(name: "com.elcim/share", binaryMessenger: registrar.messenger())
    share.setMethodCallHandler { call, result in
      guard call.method == "directory" else { result(FlutterMethodNotImplemented); return }
      let group = Bundle.main.object(forInfoDictionaryKey: "ShareGroup") as? String
      let url = group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
      result(url?.appendingPathComponent("Library/Caches/share-inbox", isDirectory: true).path)
    }
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: registrar.messenger()
    )
    nativeChannel = channel
    callIntegration.onAction = nil
    // VoIP ayri bir kanalda durur. `com.securechat/native` kanalinin Dart
    // tarafinda tek bir handler'i var (`native_call_integration.dart`) ve
    // ikinci bir handler onu sessizce degistirirdi; CallKit eylemleri o anda
    // calismaz hale gelir.
    Self.installNotificationPolicy(on: registrar.messenger())
    let voip = FlutterMethodChannel(
      name: "com.securechat/voip",
      binaryMessenger: registrar.messenger()
    )
    voipChannel = voip
    voip.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "getVoipPushToken":
        // Dart her acilista sunucu kaydini bu deger uzerinden tazeler.
        result(self?.pendingVoipToken)
      case "drainVoipPushes":
        // Dart handler'i baglanmadan once gelen uyandirmalar burada
        // bekliyor; acilista bir kez cekilir ve tampon bosaltilir.
        let pending = self?.pendingVoipPushes ?? []
        self?.pendingVoipPushes.removeAll()
        result(pending)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    if let token = pendingVoipToken {
      voip.invokeMethod("onVoipPushToken", arguments: ["token": token])
    }
    screenBroadcast.onClose = { [weak self] in self?.updateCaptureCover(scene: nil) }
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "beginIosBroadcast", "connectIosBroadcast", "waitIosBroadcastEnd", "stopIosBroadcast":
        guard let self, let attempt = call.arguments as? Int else { return result(false) }
        switch call.method {
        case "beginIosBroadcast":
          self.screenBroadcast.begin(attempt, in: registrar.viewController?.viewIfLoaded?.window, result: result)
        case "connectIosBroadcast":
          self.screenBroadcast.connect(attempt, result: result)
        case "waitIosBroadcastEnd":
          self.screenBroadcast.waitForEnd(attempt, result: result)
        default:
          self.screenBroadcast.cancel(attempt)
          result(nil)
        }
      case "acquireChatCaptureCover":
        result(self?.chatCaptureCover.acquire(on: registrar.viewController) ?? false)
      case "releaseChatCaptureCover":
        self?.chatCaptureCover.release()
        result(nil)
      case "enableScreenProtection", "enableScreenProtectionForced":
        self?.installPrivacyOverlayHooks()
        result(nil)
      case "releaseForcedScreenProtection":
        // iOS'ta debug istisnasi yok; koruma kalici kalir.
        result(nil)
      case "setKeepScreenOn":
        // Uygulama acikken ekranin kararmasini engeller; sistem ayari degismez.
        let on = (call.arguments as? [String: Any])?["on"] as? Bool ?? false
        UIApplication.shared.isIdleTimerDisabled = on
        result(nil)
      case "registerCallIntegration":
        self?.callIntegration.initialize()
        // Dart has now installed its method handler and can buffer actions
        // until CallManager subscribes.
        self?.callIntegration.onAction = { [weak self] action, callId in
          guard let channel = self?.nativeChannel else { return }
          channel.invokeMethod("nativeCallAction", arguments: ["action": action, "callId": callId])
        }
        result(nil)
      case "reportIncomingCall":
        self?.handleCallKitReport(call.arguments, incoming: true, result: result)
      case "reportOutgoingCall":
        self?.handleCallKitReport(call.arguments, incoming: false, result: result)
      case "setNativeCallActive":
        self?.handleCallKitState(call.arguments, active: true, result: result)
      case "answerNativeCall":
        guard let callId = (call.arguments as? [String: Any])?["callId"] as? String else {
          result(FlutterError(code: "INVALID_ARGUMENTS", message: "callId is missing", details: nil))
          return
        }
        self?.callIntegration.answer(callId: callId) { error in
          if let error = error {
            result(FlutterError(code: "ANSWER_CALL_FAILED", message: error.localizedDescription, details: nil))
          } else {
            result(nil)
          }
        }
      case "setCallSpeaker":
        // CallKit owns the call lifecycle, while flutter_webrtc owns the
        // AVAudioSession route. Returning false keeps that route as fallback.
        result(false)
      case "enterVideoPip":
        guard let id = call.arguments as? String, let effects = self?.videoEffects,
              let source = registrar.viewController?.view else { result(false); return }
        effects.picture(id, source: source) { result($0) }
      case "videoBlur":
        guard let args = call.arguments as? [String: Any], let id = args["id"] as? String,
              let enabled = args["enabled"] as? Bool else { result(false); return }
        result(self?.videoEffects.blur(id, enabled: enabled) ?? false)
      case "clearVideoEffects":
        self?.videoEffects.clear()
        result(nil)
      case "syncCallAudioEngine":
        self?.callIntegration.syncAudioEngineAvailability { synced in
          result(synced)
        }
      case "confirmNativeCallAnswered":
        guard let callId = (call.arguments as? [String: Any])?["callId"] as? String else {
          result(FlutterError(code: "INVALID_ARGUMENTS", message: "callId is missing", details: nil))
          return
        }
        self?.callIntegration.settleAnswer(callId: callId, connected: true)
        result(nil)
      case "reportNativeCallFailed":
        guard let callId = (call.arguments as? [String: Any])?["callId"] as? String else {
          result(FlutterError(code: "INVALID_ARGUMENTS", message: "callId is missing", details: nil))
          return
        }
        self?.callIntegration.settleAnswer(callId: callId, connected: false)
        result(nil)
      case "endNativeCall":
        self?.handleCallKitState(call.arguments, active: false, result: result)
      case "dismissIncomingCallHint":
        // PushKit yolunda Dart'tan ONCE calan, arayani bilinmeyen bir CallKit
        // aramasi VAR. Burasi bos birakildiginda, arayan kapatsa bile Dart
        // oturumu kurulmadiysa iOS calmaya devam ediyordu.
        self?.callIntegration.dismissPendingPushCall((call.arguments as? [String: Any])?["callId"] as? String)
        result(nil)
      case "startNativeCallRingback":
        result(self?.callTones.startRingback() ?? false)
      case "stopNativeCallTones":
        self?.callTones.stop()
        result(true)
      case "playNativeCallCue":
        let cue = (call.arguments as? [String: Any])?["cue"] as? String ?? ""
        result(self?.callTones.playCue(cue) ?? false)
      case "authenticateLockedChat":
        self?.authenticateLockedChat(call.arguments, result: result)
      case "getCallReadiness":
        self?.getCallReadiness(result: result)
      case "openNotificationChannelSettings":
        // iOS'ta bildirim KANALI kavrami yok; ses secimi paketlenmis
        // listeden yapiliyor. Burada yalnizca uygulamanin bildirim
        // ayarlari aciliyor (izin, banner, kilit ekrani gorunumu).
        self?.openNotificationSettings(result: result)
      case "openExternalUrl":
        guard let raw = (call.arguments as? [String: Any])?["url"] as? String,
              let url = URL(string: raw),
              url.scheme == "https",
              url.host?.isEmpty == false
        else {
          result(false)
          return
        }
        UIApplication.shared.open(url) { opened in result(opened) }
      case "addDeviceContact":
        self?.addDeviceContact(call.arguments, result: result)
      case "composeInviteSms":
        self?.composeInviteSms(call.arguments, result: result)
      case "shareInviteText":
        self?.shareInviteText(call.arguments, result: result)
      case "openCallReadinessSetting":
        self?.openCallReadinessSetting(call.arguments, result: result)
      case "getPermissionStatus":
        self?.permissionStatus(result: result)
      case "requestContactsPermission":
        self?.requestContactsPermission(result: result)
      case "readContacts":
        self?.readContacts(result: result)
      case "lookupCallContact":
        self?.lookupCallContact(call.arguments, result: result)
      case "openLocalFile":
        self?.openLocalFile(call.arguments, result: result)
      case "localVideoThumbnail":
        guard let self = self else { result(nil); return }
        self.localVideoThumbnail(call.arguments, result: result)
      case "shareLocalFile":
        self?.shareLocalFile(call.arguments, result: result)
      case "getOrCreatePushHintKey":
        do {
          result(try SecureChatPushHintKeyStore.getOrCreateEncoded())
        } catch {
          // Mesajda yalniz OSStatus kodu var; anahtarin kendisi ya da
          // Keychain sorgusu hicbir kosulda disa verilmez.
          result(FlutterError(
            code: "PUSH_HINT_KEY_FAILED",
            message: (error as NSError).code.description,
            details: nil
          ))
        }
      case "getDiagnosticsMetadata":
        result([
          "versionName": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
          "versionCode": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
          "operatingSystem": "ios",
          "osVersion": UIDevice.current.systemVersion,
          "deviceModel": UIDevice.current.model,
          "manufacturer": "Apple"
        ])
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func authenticateLockedChat(_ arguments: Any?, result: @escaping FlutterResult) {
    let values = arguments as? [String: Any]
    let title = (values?["title"] as? String)?.prefix(80) ?? "Kilitli Sohbet"
    let context = LAContext()
    context.localizedCancelTitle = "İptal"
    var error: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
      result(FlutterError(
        code: "AUTH_UNAVAILABLE",
        message: error?.localizedDescription ?? "No biometric or device credential is configured",
        details: nil
      ))
      return
    }
    context.evaluatePolicy(
      .deviceOwnerAuthentication,
      localizedReason: "\(title) sohbetine erişmek için kimliğinizi doğrulayın"
    ) { success, _ in
      DispatchQueue.main.async { result(success) }
    }
  }

  /// APNs kaydini acikca ister.
  ///
  /// Uzak bildirim jetonu olmadan Firebase FCM jetonu uretmiyor,
  /// `getToken()` bos donuyor ve kayit hic yapilmiyor. Cihaz kaydinda bu,
  /// her acilista `PUSH-FAIL [push.token-unavailable]` olarak goruldu ve
  /// iOS'ta mesaj bildirimi hic gelmedi (2026-11-05).
  ///
  /// Eskiden kayit yalniz firebase_messaging'in izin isteme yolunun YAN
  /// ETKISIYDI; izin daha once verilmisse o yol kosmayabiliyor ve jeton hic
  /// gelmiyordu. PushKit'in kendi kaydi (`PKPushRegistry`) bundan ayri ve
  /// calisiyordu, yani aramalar calarken eksik sessiz kaliyordu.
  private func requestRemoteNotificationRegistration() {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      switch settings.authorizationStatus {
      case .authorized, .provisional:
        DispatchQueue.main.async {
          UIApplication.shared.registerForRemoteNotifications()
          SecureChatCallKitIntegration.trace("remote notification registration requested")
        }
      default:
        // Izin yoksa istemek anlamsiz; izin akisi Dart tarafinda.
        SecureChatCallKitIntegration.trace("remote notifications not authorized")
      }
    }
  }

  /// APNs kaydi basarisiz oldu. Onceden bu hata HICBIR yere yazilmiyordu:
  /// jeton gelmiyordu ve sebebi gorunmuyordu.
  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    SecureChatCallKitIntegration.trace(
      "remote notification registration failed; code=\((error as NSError).code)"
    )
    super.application(
      application,
      didFailToRegisterForRemoteNotificationsWithError: error
    )
  }

  private func getCallReadiness(result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let granted: Bool
      switch settings.authorizationStatus {
      case .authorized, .provisional:
        granted = true
      default:
        granted = false
      }
      DispatchQueue.main.async {
        result([
          "battery": "notApplicable",
          "fullScreenIntent": "notApplicable",
          "notification": granted ? "granted" : "denied",
          "overlay": "notApplicable"
        ])
      }
    }
  }

  private func openNotificationSettings(result: @escaping FlutterResult) {
    guard let url = URL(string: UIApplication.openSettingsURLString) else {
      result(false)
      return
    }
    UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
  }

  private func openCallReadinessSetting(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let values = arguments as? [String: Any],
          values["kind"] as? String == "notification",
          let url = URL(string: UIApplication.openSettingsURLString) else {
      result(false)
      return
    }
    UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
  }

  private func handleCallKitReport(_ arguments: Any?, incoming: Bool, result: @escaping FlutterResult) {
    guard let values = arguments as? [String: Any],
          let callId = values["callId"] as? String,
          let peerName = values["peerName"] as? String,
          !callId.isEmpty else {
      result(FlutterError(code: "INVALID_ARGUMENTS", message: "Call arguments are missing", details: nil))
      return
    }
    let hasVideo = values["hasVideo"] as? Bool ?? false
    let redactIdentity = values["redactIdentity"] as? Bool ?? true
    let systemPeerName = redactIdentity ? "Elçim araması" : String(peerName.prefix(80))
    if incoming {
      callIntegration.reportIncoming(callId: callId, peerName: systemPeerName, hasVideo: hasVideo) { error in
        if let error = error {
          result(FlutterError(code: "CALLKIT_INCOMING_FAILED", message: error.localizedDescription, details: nil))
        } else {
          result(nil)
        }
      }
    } else {
      callIntegration.reportOutgoing(callId: callId, peerName: systemPeerName, hasVideo: hasVideo) { error in
        if let error = error {
          let nativeError = error as NSError
          result(FlutterError(
            code: "CALLKIT_OUTGOING_FAILED",
            message: error.localizedDescription,
            details: ["domain": nativeError.domain, "code": nativeError.code]
          ))
        } else {
          result(nil)
        }
      }
    }
  }

  private func handleCallKitState(_ arguments: Any?, active: Bool, result: @escaping FlutterResult) {
    guard let values = arguments as? [String: Any],
          let callId = values["callId"] as? String,
          !callId.isEmpty else {
      result(FlutterError(code: "INVALID_ARGUMENTS", message: "callId is missing", details: nil))
      return
    }
    if active {
      callIntegration.setActive(callId: callId)
      result(nil)
    } else {
      callIntegration.end(callId: callId, missed: values["missed"] as? Bool == true) { error in
        if let error = error {
          result(FlutterError(code: "CALLKIT_END_FAILED", message: error.localizedDescription, details: nil))
        } else {
          result(nil)
        }
      }
    }
  }

  /// Izin ekrani verilmis izinleri "Izin ver" diye gostermesin diye mevcut
  /// durumu SORMADAN okur (QA 2026-10-13 T8).
  private func permissionStatus(result: @escaping FlutterResult) {
    let contacts = SecureChatContactsAccess.isReadable(CNContactStore.authorizationStatus(for: .contacts))
    let microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    let camera = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let notifications = settings.authorizationStatus == .authorized ||
        settings.authorizationStatus == .provisional
      DispatchQueue.main.async {
        result([
          "notifications": notifications,
          "contacts": contacts,
          "microphone": microphone,
          "camera": camera,
        ])
      }
    }
  }

  private func requestContactsPermission(result: @escaping FlutterResult) {
    let status = CNContactStore.authorizationStatus(for: .contacts)
    if SecureChatContactsAccess.isReadable(status) {
      result(true)
      return
    }
    if status == .denied || status == .restricted {
      result(false)
      return
    }
    CNContactStore().requestAccess(for: .contacts) { _, error in
      DispatchQueue.main.async {
        if let error = error {
          result(FlutterError(code: "CONTACTS_PERMISSION_FAILED", message: error.localizedDescription, details: nil))
        } else {
          result(SecureChatContactsAccess.isReadable(CNContactStore.authorizationStatus(for: .contacts)))
        }
      }
    }
  }

  /// Read only the number already matched by local discovery; never prompt on a call.
  private func lookupCallContact(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let phone = (arguments as? [String: Any])?["phone"] as? String,
          SecureChatContactsAccess.isReadable(CNContactStore.authorizationStatus(for: .contacts))
    else { result([]); return }
    DispatchQueue.global(qos: .userInitiated).async {
      let predicate = CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: phone))
      let contacts = (try? CNContactStore().unifiedContacts(
        matching: predicate, keysToFetch: SecureChatContactsAccess.keysToFetch
      )) ?? []
      let matches = contacts.flatMap { contact in
        let name = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
        return contact.phoneNumbers.map { ["displayName": name, "phoneNumber": $0.value.stringValue] }
      }
      DispatchQueue.main.async { result(matches) }
    }
  }

  private func readContacts(result: @escaping FlutterResult) {
    guard SecureChatContactsAccess.isReadable(CNContactStore.authorizationStatus(for: .contacts)) else {
      result(FlutterError(code: "PERMISSION_DENIED", message: "Contacts permission not granted", details: nil))
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let request = CNContactFetchRequest(keysToFetch: SecureChatContactsAccess.keysToFetch)
        request.sortOrder = .userDefault
        var records: [[String: Any]] = []
        try CNContactStore().enumerateContacts(with: request) { contact, _ in
          let name = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
          for phone in contact.phoneNumbers {
            records.append([
              "displayName": name,
              "phoneNumber": phone.value.stringValue,
              "avatarUri": NSNull()
            ])
          }
        }
        DispatchQueue.main.async { result(records) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "CONTACTS_READ_FAILED", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func localVideoThumbnail(_ arguments: Any?, result: @escaping FlutterResult) {
    // Fail closed before opening a file or allocating a media decoder.
    guard let values = arguments as? [String: Any],
          let isViewOnce = values["isViewOnce"] as? Bool, !isViewOnce,
          let path = values["path"] as? String, !path.isEmpty,
          videoThumbnailQueue.operationCount < 24 else {
      result(nil)
      return
    }
    let maxSize = max(1, min(320, (values["maxSize"] as? NSNumber)?.intValue ?? 320))
    videoThumbnailQueue.addOperation {
      let data: Data? = autoreleasepool {
        guard let url = SecureChatPrivateFilePolicy.validatedURL(path: path) else { return nil }
        let root = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
          .appendingPathComponent("Library/Application Support/media", isDirectory: true)
          .standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(root.path + "/") else { return nil }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: CGFloat(maxSize), height: CGFloat(maxSize))
        defer {
          generator.cancelAllCGImageGeneration()
          asset.cancelLoading()
        }
        do {
          let frame = try generator.copyCGImage(at: .zero, actualTime: nil)
          return UIImage(cgImage: frame).jpegData(compressionQuality: 0.8)
        } catch {
          return nil
        }
      }
      DispatchQueue.main.async {
        result(data.map { FlutterStandardTypedData(bytes: $0) })
      }
    }
  }

  private func openLocalFile(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let url = validatedMediaURL(arguments, result: result) else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self = self, let presenter = self.topViewController() else {
        result(FlutterError(code: "NO_PRESENTER", message: "File viewer is unavailable", details: nil))
        return
      }
      let controller = UIDocumentInteractionController(url: url)
      self.documentController = controller
      if controller.presentPreview(animated: true) ||
          controller.presentOpenInMenu(from: presenter.view.bounds, in: presenter.view, animated: true) {
        result(nil)
      } else {
        result(FlutterError(code: "FILE_OPEN_FAILED", message: "No application can open this file", details: nil))
      }
    }
  }

  private func shareLocalFile(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let url = validatedMediaURL(arguments, result: result) else { return }
    DispatchQueue.main.async { [weak self] in
      guard let presenter = self?.topViewController() else {
        result(FlutterError(code: "NO_PRESENTER", message: "Share sheet is unavailable", details: nil))
        return
      }
      let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
      if let popover = controller.popoverPresentationController {
        popover.sourceView = presenter.view
        popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY, width: 1, height: 1)
      }
      presenter.present(controller, animated: true) { result(nil) }
    }
  }

  private func validatedMediaURL(_ arguments: Any?, result: FlutterResult) -> URL? {
    guard let values = arguments as? [String: Any],
          let path = values["path"] as? String,
          !path.isEmpty else {
      result(FlutterError(code: "INVALID_ARGUMENTS", message: "File path is missing", details: nil))
      return nil
    }
    guard let url = SecureChatPrivateFilePolicy.validatedURL(path: path) else {
      result(FlutterError(
        code: "FILE_NOT_ALLOWED",
        message: "Only retained media and local redacted diagnostics may leave private app storage",
        details: nil
      ))
      return nil
    }
    return url
  }

  /// Sistemin "yeni kisi" ekranini ad ve numara dolu acar. Kaydi kullanici
  /// yapar; uygulama rehbere kendisi yazmaz.
  private func addDeviceContact(_ arguments: Any?, result: @escaping FlutterResult) {
    let values = arguments as? [String: Any]
    let phone = (values?["phone"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
    let name = (values?["name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
    guard !phone.isEmpty, phone.count <= 32 else {
      result(false)
      return
    }
    DispatchQueue.main.async { [weak self] in
      guard let self = self, let presenter = self.topViewController() else {
        result(false)
        return
      }
      let contact = CNMutableContact()
      contact.givenName = String(name.prefix(100))
      contact.phoneNumbers = [
        CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: phone))
      ]
      let editor = CNContactViewController(forNewContact: contact)
      editor.contactStore = CNContactStore()
      editor.delegate = self.contactEditorDelegate
      let navigation = UINavigationController(rootViewController: editor)
      presenter.present(navigation, animated: true) { result(true) }
    }
  }

  private let contactEditorDelegate = SecureChatContactEditorDelegate()

  private let messageComposeDelegate = SecureChatMessageComposeDelegate()

  /// Davet metnini sistemin mesaj ekraninda acar. Mesaji kullanici gonderir.
  private func composeInviteSms(_ arguments: Any?, result: @escaping FlutterResult) {
    let values = arguments as? [String: Any]
    let phone = (values?["phone"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
    let body = (values?["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !phone.isEmpty, phone.count <= 32, !body.isEmpty, body.count <= 1000 else {
      result(false)
      return
    }
    DispatchQueue.main.async { [weak self] in
      guard let self = self,
            MFMessageComposeViewController.canSendText(),
            let presenter = self.topViewController() else {
        result(false)
        return
      }
      let composer = MFMessageComposeViewController()
      composer.recipients = [phone]
      composer.body = body
      composer.messageComposeDelegate = self.messageComposeDelegate
      presenter.present(composer, animated: true) { result(true) }
    }
  }

  /// Davet metnini sistemin paylasim ekraniyla baska bir uygulamaya verir.
  private func shareInviteText(_ arguments: Any?, result: @escaping FlutterResult) {
    let text = ((arguments as? [String: Any])?["text"] as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !text.isEmpty, text.count <= 1000 else {
      result(false)
      return
    }
    DispatchQueue.main.async { [weak self] in
      guard let presenter = self?.topViewController() else {
        result(false)
        return
      }
      let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
      // iPad'de paylasim ekrani bir kaynaga baglanmadan acilirsa uygulama coker.
      sheet.popoverPresentationController?.sourceView = presenter.view
      sheet.popoverPresentationController?.sourceRect = CGRect(
        x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
      sheet.popoverPresentationController?.permittedArrowDirections = []
      presenter.present(sheet, animated: true) { result(true) }
    }
  }

  private func topViewController() -> UIViewController? {
    guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
          let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else { return nil }
    var current = root
    while let presented = current.presentedViewController { current = presented }
    if let navigation = current as? UINavigationController { return navigation.visibleViewController ?? navigation }
    if let tabs = current as? UITabBarController { return tabs.selectedViewController ?? tabs }
    return current
  }

  @objc private func userDidTakeScreenshot() {
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.chatCaptureCover.isInstalled,
            let presenter = self.topViewController(),
            !(presenter.presentedViewController is UIAlertController) else { return }
      let warning = UIAlertController(
        title: "Ekran görüntüsü algılandı",
        message: "iOS ekran görüntüsünü teknik olarak engellemez. Görüntü cihazınızdan çıkmadan önce hassas içerik barındırmadığından emin olun.",
        preferredStyle: .alert
      )
      warning.addAction(UIAlertAction(title: "Tamam", style: .default))
      presenter.present(warning, animated: true)
    }
  }

  private func installPrivacyOverlayHooks() {
    guard !privacyOverlayHooksInstalled else { return }
    privacyOverlayHooksInstalled = true
    NotificationCenter.default.addObserver(
      forName: UIScene.willDeactivateNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.showPrivacyOverlay()
    }
    NotificationCenter.default.addObserver(
      forName: UIScene.didActivateNotification,
      object: nil,
      queue: .main
    ) { [weak self] note in
      self?.updateCaptureCover(scene: note.object as? UIWindowScene)
    }
    NotificationCenter.default.addObserver(
      forName: UIScreen.capturedDidChangeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.updateCaptureCover(scene: nil)
    }
    updateCaptureCover(scene: nil)
  }

  func updateCaptureCover(scene: UIWindowScene?) {
    guard let scene = scene ?? (UIApplication.shared.connectedScenes.first as? UIWindowScene) else { return }
    let window = scene.windows.first(where: { $0.rootViewController is FlutterViewController })
    chatCaptureCover.protectApplication(on: window?.rootViewController)
    if scene.activationState != .foregroundActive ||
        (scene.screen.isCaptured && window.map({ screenBroadcast.covers($0) }) != true) {
      showPrivacyOverlay()
    } else {
      hidePrivacyOverlay()
    }
  }

  private func showPrivacyOverlay() {
    guard privacyOverlay == nil,
          let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
          let window = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first else { return }
    let overlay = UIView(frame: window.bounds)
    overlay.backgroundColor = .black
    overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    window.addSubview(overlay)
    privacyOverlay = overlay
  }

  private func hidePrivacyOverlay() {
    privacyOverlay?.removeFromSuperview()
    privacyOverlay = nil
  }
}

/// Push ipucu anahtari — sunucunun muhurledigi tur ipucunu cozen 32 bayt.
///
/// Android karsiligi `PushHintKeyStore`: Keystore anahtariyla sarmalanmis,
/// URL-safe base64 (padding'siz) olarak donuyor. Sunucu tam 32 bayt bekliyor
/// (`PushHintCipher`).
///
/// Erisilebilirlik sinifi KRITIK: `kSecAttrAccessibleAfterFirstUnlock…`.
/// `WhenUnlocked` ile anahtar, VoIP push cihaz kilitliyken geldiginde — yani
/// tam ihtiyac duyulan anda — okunamaz ve ipucu cozulemez.
///
/// `ThisDeviceOnly` eki iCloud Keychain senkronunu engeller: anahtarin cihaz
/// disina cikmamasi gizlilik sozlesmesinin geregi.
///
/// Anahtar KALICI olmak zorunda. Sunucu onu kayitla birlikte sakliyor ve
/// ipucunu onunla muhurluyor; her acilista yeni anahtar uretilirse gelen
/// butun ipuclari cozulemez hale gelir.
enum SecureChatPushHintKeyStore {
  private static let service = "com.securechat.push-hint"
  private static let account = "device_hint_key_v1"
  private static let keyByteCount = 32

  static func getOrCreateEncoded() throws -> String {
    if let existing = try read() { return encode(existing) }
    var raw = Data(count: keyByteCount)
    let generated = raw.withUnsafeMutableBytes { buffer -> Int32 in
      guard let base = buffer.baseAddress else { return errSecParam }
      return SecRandomCopyBytes(kSecRandomDefault, keyByteCount, base)
    }
    guard generated == errSecSuccess else { throw failure(generated) }
    try write(raw)
    guard let stored = try read() else { throw failure(errSecItemNotFound) }
    return encode(stored)
  }

  static func openCallReference(_ value: Any?) -> String? {
    guard let encoded = value as? String, let bytes = Data(base64Encoded: encoded),
          bytes.count == 98, let raw = try? read(),
          let box = try? AES.GCM.SealedBox(combined: bytes) else { return nil }
    let key = HMAC<SHA256>.authenticationCode(for: Data("elcim.call-reference.v1".utf8), using: SymmetricKey(data: raw))
    guard let data = try? AES.GCM.open(box, using: SymmetricKey(data: Data(key))),
          let ref = String(data: data, encoding: .utf8),
          ref.range(of: "^offer-[0-9a-f]{64}$", options: .regularExpression) != nil else { return nil }
    return ref
  }

  static func readAlertKey() -> SymmetricKey? {
    guard let raw = try? read() else { return nil }
    let key = HMAC<SHA256>.authenticationCode(
      for: Data("elcim.read-alert.v1".utf8), using: SymmetricKey(data: raw)
    )
    return SymmetricKey(data: Data(key))
  }

  static func openReadReference(_ value: Any?, using key: SymmetricKey) -> String? {
    guard let value = value as? String, let bytes = Data(base64Encoded: value),
          bytes.count == 60, let box = try? AES.GCM.SealedBox(combined: bytes),
          let token = try? AES.GCM.open(box, using: key), token.count == 32 else { return nil }
    return encode(token)
  }

  private static func read() throws -> Data? {
    var query = baseQuery()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess else { throw failure(status) }
    // Beklenen uzunlukta olmayan bir kayit bozuk: silinir ve yeniden
    // uretilir. Yanlis uzunluktaki bir anahtari sunucuya gondermek, hicbir
    // ipucunun cozulemedigi sessiz bir duruma yol acardi.
    guard let data = item as? Data, data.count == keyByteCount else {
      SecItemDelete(baseQuery() as CFDictionary)
      return nil
    }
    return data
  }

  private static func write(_ raw: Data) throws {
    var attributes = baseQuery()
    attributes[kSecValueData as String] = raw
    attributes[kSecAttrAccessible as String] =
      kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let status = SecItemAdd(attributes as CFDictionary, nil)
    if status == errSecDuplicateItem {
      // Baska bir is parcasi ayni anda yazdi; onun degeri gecerlidir.
      return
    }
    guard status == errSecSuccess else { throw failure(status) }
  }

  private static func baseQuery() -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }

  private static func encode(_ raw: Data) -> String {
    raw.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  private static func failure(_ status: OSStatus) -> NSError {
    NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: nil)
  }
}

/// PushKit — kilitli ya da kapatilmis iPhone'u aramaya uyandiran tek yol.
///
/// `background` push bunu yapamiyor: Apple onlari oncelik 5'e zorluyor ve
/// kullanici uygulamayi kaydirarak kapattiysa hic teslim etmiyor. Sunucu bu
/// yuzden cagri uyandirmalarini Firebase'i atlayip dogrudan APNs'e
/// `apns-push-type: voip` ile gonderiyor (`ApnsVoipPushSender`).
extension AppDelegate: PKPushRegistryDelegate {
  func pushRegistry(
    _ registry: PKPushRegistry,
    didUpdate pushCredentials: PKPushCredentials,
    for type: PKPushType
  ) {
    guard type == .voIP else { return }
    // APNs `/3/device/<token>` yolunda onaltilik bekliyor; base64 degil.
    let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
    pendingVoipToken = token
    voipChannel?.invokeMethod("onVoipPushToken", arguments: ["token": token])
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didInvalidatePushTokenFor type: PKPushType
  ) {
    guard type == .voIP else { return }
    // Bos dizgi "kaydi sil" demek. Olu bir token tutmak her aramada bosa bir
    // APNs istegi ve Apple tarafinda kisitlama demek.
    pendingVoipToken = nil
    voipChannel?.invokeMethod("onVoipPushToken", arguments: ["token": ""])
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didReceiveIncomingPushWith payload: PKPushPayload,
    for type: PKPushType,
    completion: @escaping () -> Void
  ) {
    guard type == .voIP else {
      completion()
      return
    }
    // Sira burada kritik ve pazarlige kapali: iOS her VoIP push'tan sonra
    // SENKRON olarak bir gelen cagri bildirilmesini sart kosuyor. Agi, Dart'i
    // ya da veritabanini beklemek uygulamanin oldurulmesine ve VoIP push
    // hakkinin geri alinmasina yol acar. Bu yuzden once cagri bildirilir,
    // kimin aradigi sonra ogrenilir.
    //
    // Muhurlenmis arama referansi ayni teklifi esler. Arayan adi
    // cihazda jenerik baslar ve Dart baglanip
    // ciphertext'i cozdukten sonra `CXCallUpdate` ile yerine konur.
    let ref = SecureChatPushHintKeyStore.openCallReference(payload.dictionaryPayload["r"])
    let callId = ref ?? (payload.dictionaryPayload["c"] as? String) ?? UUID().uuidString
    let hint = payload.dictionaryPayload["k"] as? String ?? ""
    let hasCallId = ref != nil || payload.dictionaryPayload["c"] != nil
    SecureChatCallKitIntegration.trace(
      "push received; hasCallId=\(hasCallId) hasHint=\(!hint.isEmpty)"
    )
    callIntegration.reportIncoming(
      callId: callId,
      peerName: "Elçim aramasi",
      hasVideo: false,
      fromPush: true
    ) { [weak self] error in
      let code = (error as NSError?)?.code
      let reason = code == nil ? "none" : String(code!)
      SecureChatCallKitIntegration.trace("push ring reported; error=\(reason)")
      // Cagri bildirimi reddedilse bile completion cagrilmak zorunda; aksi
      // halde iOS push'u tamamlanmamis sayar.
      // Once tampona, sonra kanala: Dart dinlemiyorsa olay kaybolmaz.
      if let self {
        self.pendingVoipPushes.append(["callId": callId, "hint": hint])
        if self.pendingVoipPushes.count > Self.maxPendingVoipPushes {
          self.pendingVoipPushes.removeFirst(
            self.pendingVoipPushes.count - Self.maxPendingVoipPushes
          )
        }
      }
      self?.voipChannel?.invokeMethod("onVoipPush", arguments: [
        "callId": callId,
        "hint": hint,
      ])
      completion()
    }
  }
}

/// The Dart layer stores sessions, keys, databases, media and redacted crash
/// reports below Application Support. Native open/share operations must never
/// turn a compromised or malformed Dart path into an exfiltration primitive.
enum SecureChatPrivateFilePolicy {
  private static let allowedRelativeRoots = [
    "Library/Application Support/media",
    "Library/Application Support/crash_logs"
  ]

  static func validatedURL(
    path: String,
    homeURL: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
    fileManager: FileManager = .default
  ) -> URL? {
    let home = homeURL.standardizedFileURL.resolvingSymlinksInPath()
    let candidate = URL(fileURLWithPath: path)
      .standardizedFileURL
      .resolvingSymlinksInPath()
    let allowed = allowedRelativeRoots
      .map { home.appendingPathComponent($0, isDirectory: true).standardizedFileURL }
      .contains { root in
        candidate.path.hasPrefix(root.path + "/")
      }
    guard allowed else { return nil }

    var isDirectory: ObjCBool = false
    let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey])
    guard fileManager.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
          !isDirectory.boolValue,
          values?.isRegularFile == true else {
      return nil
    }
    return candidate
  }
}

final class SecureChatCallTonePlayer: NSObject, AVAudioPlayerDelegate {
  private var player: AVAudioPlayer?
  private var audioActive = false
  private var wantsRingback = false
  private var pendingCue: String?
  private let playHandler: ((String, Int) -> Bool)?
  private let stopHandler: (() -> Void)?

  init(
    playHandler: ((String, Int) -> Bool)? = nil,
    stopHandler: (() -> Void)? = nil
  ) {
    self.playHandler = playHandler
    self.stopHandler = stopHandler
    super.init()
  }

  func startRingback() -> Bool {
    pendingCue = nil
    wantsRingback = true
    // Dart can enter the outgoing call screen before CallKit activates audio.
    // Retain the request until CallKit has control of the audio route.
    guard audioActive else { return true }
    _ = play(resource: "elcim_ringback", loops: -1)
    // Native owns iOS call tones; never fall back to just_audio and compete
    // with CallKit for AVAudioSession ownership.
    return true
  }

  func setAudioActive(_ active: Bool) {
    guard active != audioActive else { return }
    audioActive = active
    if !active {
      stopPlayer()
      return
    }
    if let cue = pendingCue {
      pendingCue = nil
      _ = playCueNow(cue)
      return
    }
    guard wantsRingback else { return }
    _ = play(resource: "elcim_ringback", loops: -1)
  }

  func playCue(_ cue: String) -> Bool {
    switch cue {
    case "connected":
      wantsRingback = false
      // CallKit activates the audio session asynchronously. Defer the short
      // connected cue until activation so Dart never falls back to just_audio
      // and competes with CallKit for AVAudioSession ownership.
      guard audioActive else {
        pendingCue = cue
        return true
      }
      pendingCue = nil
      _ = playCueNow(cue)
      return true
    case "ended":
      wantsRingback = false
      pendingCue = nil
      // If CallKit already deactivated the call audio session, skip the cue
      // cleanly rather than returning false and waking just_audio.
      guard audioActive else {
        stopPlayer()
        return true
      }
      _ = playCueNow(cue)
      return true
    default:
      return false
    }
  }

  private func playCueNow(_ cue: String) -> Bool {
    switch cue {
    case "connected":
      return play(resource: "elcim_call_connected", loops: 0)
    case "ended":
      return play(resource: "elcim_call_ended", loops: 0)
    default:
      return false
    }
  }

  func stop() {
    wantsRingback = false
    pendingCue = nil
    stopPlayer()
  }

  private func stopPlayer() {
    if let stopHandler {
      stopHandler()
      return
    }
    player?.stop()
    player = nil
  }

  private func play(resource: String, loops: Int) -> Bool {
    if let playHandler {
      return playHandler(resource, loops)
    }
    stopPlayer()
    guard let url = Bundle.main.url(forResource: resource, withExtension: "wav") else {
      return false
    }
    do {
      let next = try AVAudioPlayer(contentsOf: url)
      next.delegate = self
      next.numberOfLoops = loops
      next.volume = 0.9
      next.prepareToPlay()
      guard next.play() else { return false }
      player = next
      return true
    } catch {
      return false
    }
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    if self.player === player { self.player = nil }
  }
}

final class SecureChatProximityController {
  private let setMonitoring: (Bool) -> Void
  private let isReceiver: () -> Bool
  private var calls: [UUID: Bool] = [:]
  private var audioActive = false
  private var enabled = false

  init(
    setMonitoring: @escaping (Bool) -> Void = { UIDevice.current.isProximityMonitoringEnabled = $0 },
    isReceiver: @escaping () -> Bool = {
      AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .builtInReceiver }
    }
  ) {
    self.setMonitoring = setMonitoring
    self.isReceiver = isReceiver
  }

  func start(_ uuid: UUID, hasVideo: Bool) {
    calls[uuid] = hasVideo
    refresh()
  }

  func end(_ uuid: UUID) {
    calls.removeValue(forKey: uuid)
    refresh()
  }

  func setAudioActive(_ active: Bool) {
    audioActive = active
    refresh()
  }

  func refresh() {
    let next = audioActive && calls.values.contains(false) &&
      !calls.values.contains(true) && isReceiver()
    guard next != enabled else { return }
    setMonitoring(next)
    enabled = next
  }

  func reset() {
    calls.removeAll()
    audioActive = false
    refresh()
  }
}

final class SecureChatCallKitIntegration: NSObject, CXProviderDelegate {
  typealias TransactionRequester = (CXTransaction, @escaping (Error?) -> Void) -> Void
  typealias IncomingReporter = (UUID, CXCallUpdate, @escaping (Error?) -> Void) -> Void
  typealias CallUpdater = (UUID, CXCallUpdate) -> Void
  typealias CallEndReporter = (UUID, CXCallEndedReason) -> Void
  typealias EngineAvailabilitySetter = (Bool, Bool, @escaping (Bool) -> Void) -> Void
  typealias AudioSessionLifecycle = (Bool, AVAudioSession) -> Void

  private static let engineAvailabilityQueue = DispatchQueue(
    label: "com.elcim.app.webrtc-audio-availability",
    qos: .userInitiated
  )

  var onAction: ((String, String) -> Void)? {
    didSet {
      guard oldValue == nil, let onAction else { return }
      // Only live, unanswered CallKit actions survive until Dart is ready.
      for uuid in Array(pendingAnswerActions.keys) {
        if let callId = callIdByUuid[uuid] { onAction("answer", callId) }
      }
    }
  }
  var onAudioActive: ((Bool) -> Void)?
  private var provider: CXProvider?
  private let requestTransaction: TransactionRequester
  private let incomingReporter: IncomingReporter?
  private let callUpdater: CallUpdater?
  private let callEndReporter: CallEndReporter?
  private let audioConfigurator: (() -> Bool)?
  private let audioSessionLifecycle: AudioSessionLifecycle
  private var engineAvailabilitySetter: EngineAvailabilitySetter?
  private weak var mainWebRtcPlugin: FlutterWebRTCPlugin?
  private(set) var isAudioActive = false
  private var rtcAudioSessionActivated = false
  private var activeAudioSession: AVAudioSession?
  // Reserve before calling CallKit: its completion is asynchronous. Both
  // PushKit and Dart must join the same operation while it is in flight.
  private final class IncomingReport {
    var completions: [(Error?) -> Void]
    var resolvedUpdate: CXCallUpdate?
    var cancellationReason: CXCallEndedReason = .failed

    init(completion: @escaping (Error?) -> Void) {
      completions = [completion]
    }

    func finish(_ error: Error?) {
      let callbacks = completions
      completions.removeAll()
      callbacks.forEach { $0(error) }
    }
  }
  private var incomingReports: [UUID: IncomingReport] = [:]
  private var incomingUpdates: [UUID: CXCallUpdate] = [:]
  private var uuidByCallId: [String: UUID] = [:]
  private var callIdByUuid: [UUID: String] = [:]
  private var answerCompletions: [UUID: (Error?) -> Void] = [:]
  /// Arama yolunun teshis izi. Kimlik, numara, ad veya ipucu ICERMEZ:
  /// yalniz asama adi, mantiksal bayraklar ve hata kodu yazilir.
  ///
  /// `NSLog("%@", x)` yolu kullanilmiyor: birlesik kayit sistemi dinamik
  /// argumani varsayilan olarak OZEL sayip `<private>` ile gizliyor. Burada
  /// alt sistem acikca veriliyor ve bicim `%{public}@` ile isaretleniyor, ki
  /// `log show --predicate 'subsystem == "com.elcim.app"'` ile okunabilsin.
  private static let traceLog = OSLog(
    subsystem: "com.elcim.app",
    category: "callkit"
  )

  static func trace(_ stage: String) {
    os_log("[callkit] %{public}@", log: traceLog, type: .default, stage)
  }
  /// CallKit ekranindan kabul edilmis, ama henuz baglanti kurulmadigi icin
  /// tamamlanmamis kabul eylemleri. Apple: "If the recipient of a call
  /// answers before the app establishes a connection to your server, don't
  /// fulfill the CXAnswerCallAction object immediately."
  private var pendingAnswerActions: [UUID: CXAnswerCallAction] = [:]
  private var videoByUuid: [UUID: Bool] = [:]
  /// CallKit'e bildirilmis ve henuz kapanmamis aramalar.
  private var reportedUuids: Set<UUID> = []
  /// The current incoming call may still be awaiting CallKit's completion.
  /// Reserve its identity synchronously for either arrival order. The capture
  /// at 10:07:50 had push receipt at .480, Dart reporting at .485 and the
  /// first CallKit completion only at .507: completion-only state is too late.
  /// Legacy 1:1 pushes/SDP have no shared call ID, so this joins the current
  /// incoming call. Distinguishing delayed pushes from different calls needs
  /// a shared protocol call ID; it cannot be inferred from callback timing.
  private var dartReportedUuid: UUID?
  private var pendingPushUuid: UUID?
  /// Push aramasi, Dart raporu gelmeden kullanici tarafindan kapatildiysa
  /// kapanma ani. Gercek rapor bu pencere icinde gelirse telefon yeniden
  /// caldirilmaz; karsi tarafa reddetme gitsin diye Dart'a `end` verilir.
  /// Yalniz O ANKI push calmasi icin gecerli. Yeni bir push calmasi
  /// bildirildiginde SIFIRLANIR: yeni push yeni bir arama demek ve onceki
  /// aramanin reddi onu baglamaz.
  ///
  /// Eskiden global bir damgaydi ve penceresi 60 saniyeydi: ust uste yapilan
  /// aramalarda onceki aramanin bitisi, SONRAKI aramanin Dart raporunu
  /// yutuyordu. Sonuc iki katli oluyordu -- gercek arayan adini tasiyan
  /// devralma hic olmuyor (ekranda jenerik ad kaliyor) ve Dart'a `end`
  /// verildigi icin arama oluyordu (2026-11-05 cihaz olcumu:
  /// "report skipped: push ring already declined" ardindan "end action").
  private var endedOffers: [String: (uuid: UUID, at: Date)] = [:]
  private var pendingPushEndedAt: Date?
  /// Dart raporu, reddedilen calmadan hemen sonra gelir. Onceki 60 saniye
  /// bir aramanin suresinden uzundu ve sonraki aramayi kapsiyordu.
  private static let pushDeclineWindow: TimeInterval = 10
  private let proximity = SecureChatProximityController()
  private var audioRouteObserver: NSObjectProtocol?

  init(
    incomingReporter: IncomingReporter? = nil,
    callUpdater: CallUpdater? = nil,
    callEndReporter: CallEndReporter? = nil,
    audioConfigurator: (() -> Bool)? = nil,
    audioSessionLifecycle: AudioSessionLifecycle? = nil,
    engineAvailabilitySetter: EngineAvailabilitySetter? = nil,
    requestTransaction: TransactionRequester? = nil
  ) {
    let controller = CXCallController()
    self.incomingReporter = incomingReporter
    self.callUpdater = callUpdater
    self.callEndReporter = callEndReporter
    self.audioConfigurator = audioConfigurator
    self.audioSessionLifecycle = audioSessionLifecycle ?? { active, session in
      if active {
        RTCAudioSession.sharedInstance().audioSessionDidActivate(session)
      } else {
        RTCAudioSession.sharedInstance().audioSessionDidDeactivate(session)
      }
    }
    self.engineAvailabilitySetter = engineAvailabilitySetter
    self.requestTransaction = requestTransaction ?? { transaction, completion in
      controller.request(transaction, completion: completion)
    }
    super.init()
    audioRouteObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.proximity.refresh()
    }
  }

  deinit {
    if let observer = audioRouteObserver { NotificationCenter.default.removeObserver(observer) }
    proximity.reset()
  }

  func initialize() {
    // Tests supply the CallKit boundary and control when it completes.
    if incomingReporter != nil { return }
    guard provider == nil else { return }
    let configuration = CXProviderConfiguration(localizedName: "Elçim")
    configuration.includesCallsInRecents = true
    configuration.supportsVideo = true
    configuration.maximumCallGroups = 1
    configuration.maximumCallsPerCallGroup = 2
    configuration.supportedHandleTypes = [.generic]
    configuration.ringtoneSound = "elcim_bell.wav"
    let value = CXProvider(configuration: configuration)
    value.setDelegate(self, queue: .main)
    provider = value
  }

  func reportIncoming(
    callId: String,
    peerName: String,
    hasVideo: Bool,
    fromPush: Bool = false,
    completion: @escaping (Error?) -> Void
  ) {
    initialize()
    let update = CXCallUpdate()
    update.remoteHandle = CXHandle(type: .generic, value: peerName)
    update.localizedCallerName = peerName
    update.hasVideo = hasVideo

    let correlated = callId.hasPrefix("offer-")
    endedOffers = endedOffers.filter { Date().timeIntervalSince($0.value.at) < Self.pendingRingTimeout }
    if correlated, let ended = endedOffers[callId] {
      if fromPush {
        // PushKit requires a new-call report, including for a delayed duplicate.
        let finished: (Error?) -> Void = { [weak self] error in
          DispatchQueue.main.async {
            if error == nil { self?.reportCallEnded(ended.uuid, reason: .remoteEnded) }
            completion(error)
          }
        }
        if let incomingReporter { incomingReporter(ended.uuid, update, finished) }
        else { provider?.reportNewIncomingCall(with: ended.uuid, update: update, completion: finished) }
      } else {
        onAction?("end", callId)
        completion(nil)
      }
      return
    }
    if fromPush, let existing = dartReportedUuid,
       callIdByUuid[existing] != nil, (!correlated || callIdByUuid[existing] == callId) {
      // Push'un kimligi yok: ayni aramaya BILDIRILIR. Cozulmus arayan adi
      // ve video bayragi jenerik push yer tutucusuyla EZILMEZ.
      Self.trace("push reported onto the Dart call")
      reportPushRing(existing, fallback: update, completion: completion)
      return
    }
    if fromPush, let pending = pendingPushUuid, !correlated || callIdByUuid[pending] == callId {
      reportPushRing(pending, fallback: update, completion: completion)
      return
    }
    if !fromPush {
      // Kullanici push aramasini zaten reddetmis: yeniden caldirmak yerine
      // Dart'a bitirme eylemi verilir, karsi taraf RINGING'de kalmaz.
      if let endedAt = pendingPushEndedAt,
         Date().timeIntervalSince(endedAt) < Self.pushDeclineWindow {
        pendingPushEndedAt = nil
        Self.trace("report skipped: push ring already declined")
        onAction?("end", callId)
        DispatchQueue.main.async { completion(nil) }
        return
      }
      // Push aramasi hala caliyor: ayni CallKit kimligi DEVRALINIR, yalniz
      // adi ve video bayragi guncellenir.
      if let pending = pendingPushUuid, callIdByUuid[pending]?.hasPrefix("offer-") != true || callIdByUuid[pending] == callId {
        pendingPushUuid = nil
        Self.trace("push ring taken over by the Dart call")
        dartReportedUuid = pending
        rebind(uuid: pending, to: callId)
        videoByUuid[pending] = hasVideo
        incomingUpdates[pending] = update
        if let report = incomingReports[pending] {
          report.resolvedUpdate = update
        } else {
          updateCall(pending, update: update)
        }
        completeOrJoinIncomingReport(pending, completion: completion)
        return
      }
    }

    let uuid = remember(callId: callId)
    videoByUuid[uuid] = hasVideo
    if let report = incomingReports[uuid] {
      if !fromPush {
        report.resolvedUpdate = update
        incomingUpdates[uuid] = update
        report.completions.append(completion)
        return
      }
      reportPushRing(uuid, fallback: update, completion: completion)
      return
    }
    // Ayni kimlik yeniden raporlanirsa yeni arama acmak yerine guncelle;
    // `reportNewIncomingCall` var olan UUID icin hata verir.
    if fromPush, reportedUuids.contains(uuid) {
      reportPushRing(uuid, fallback: update, completion: completion)
      return
    }
    if reportedUuids.contains(uuid) {
      Self.trace("existing ring updated; fromPush=\(fromPush)")
      updateCall(uuid, update: update)
      DispatchQueue.main.async { completion(nil) }
      return
    }
    incomingUpdates[uuid] = update
    if fromPush {
      pendingPushUuid = uuid
      pendingPushEndedAt = nil
    } else {
      dartReportedUuid = uuid
    }
    startIncomingReport(uuid, update: update, fromPush: fromPush, completion: completion)
  }

  private func startIncomingReport(
    _ uuid: UUID, update: CXCallUpdate, fromPush: Bool,
    completion: @escaping (Error?) -> Void
  ) {
    let wasReported = reportedUuids.contains(uuid)
    let report = IncomingReport(completion: completion)
    incomingReports[uuid] = report
    // CallKit'e BILDIRILEN son guncelleme. Gec gelen bir push ayni aramayi
    // yeniden bildirmek zorunda (bkz. `reportPushRing`) ve bunu cozulmus
    // adla yapmali; yoksa jenerik yer tutucu gercek adin yerine gecerdi.
    incomingUpdates[uuid] = update
    let completed: (Error?) -> Void = { [weak self] error in
      DispatchQueue.main.async {
        guard let self else {
          report.finish(error)
          return
        }
        guard self.incomingReports[uuid] === report else {
          // End/reset may have removed the call while CallKit was deciding.
          // A late success must not resurrect it or replace a newer call.
          if error == nil { self.reportCallEnded(uuid, reason: report.cancellationReason) }
          return
        }
        self.incomingReports.removeValue(forKey: uuid)
        // A late push must still be reported to CallKit. Reuse the SAME
        // UUID; CallKit may reject it as already present. That is success
        // for this push, not a reason to destroy the ongoing Dart call.
        let nativeError = error as NSError?
        let alreadyReported = wasReported && nativeError?.domain == CXErrorDomainIncomingCall &&
          nativeError?.code == CXErrorCodeIncomingCallError.Code.callUUIDAlreadyExists.rawValue
        let result = alreadyReported ? nil : error
        let code = (error as NSError?)?.code
        let reason = code == nil ? "none" : String(code!)
        let stage = wasReported ? "existing incoming re-reported" : "new incoming reported"
        Self.trace("\(stage); fromPush=\(fromPush) error=\(reason)")
        if result == nil {
          self.reportedUuids.insert(uuid)
          if let resolved = report.resolvedUpdate {
            self.updateCall(uuid, update: resolved)
          }
          if !wasReported && self.pendingPushUuid == uuid {
            self.expirePendingPushRing(uuid)
          }
        } else if !wasReported {
          self.forget(uuid: uuid)
        }
        report.finish(result)
      }
    }
    Self.trace("incoming report started; fromPush=\(fromPush) existing=\(wasReported)")
    if let incomingReporter {
      incomingReporter(uuid, update, completed)
    } else {
      provider?.reportNewIncomingCall(with: uuid, update: update, completion: completed)
    }
  }

  /// VoIP push'u icin GELEN ARAMA BILDIRIR; var olan bir aramaya bile.
  ///
  /// `PKPushRegistry`, `didReceiveIncomingPushWith` geri dondugunde
  /// `reportNewIncomingCall` ile kurulan bir bayragi kontrol ediyor ve bayrak
  /// yoksa uygulamayi OLDURUYOR -- Apple DTS'in ifadesiyle: "When
  /// reportNewIncomingCall is called, it sets a flag inside PKPushRegistry
  /// noting that a call has been reported. When you return from
  /// didReceiveIncomingPushWith, PKPushRegistry checks that flag and
  /// terminates your app if a call hasn't been reported."
  ///
  /// `reportCall(with:updated:)` ya da ucustaki bir rapora katilmak bu
  /// bayragi KURMUYOR. Ikinci aramada uygulama bu yuzden oluyordu: push
  /// isleyicisi bildirim yapmadan donuyor, iOS sureci olduruyor, Dart'in
  /// arama oturumu onunla birlikte gidiyor ve kabul/ret hicbir yere
  /// ulasmiyordu. Her turda yeni bir pid gorulmesinin sebebi de bu.
  ///
  /// Ayni UUID ile yeniden bildirmek CallKit tarafinda yinelenen kimlik
  /// hatasi dondurebilir; onemsiz, cunku arama zaten ekranda ve bayrak
  /// kurulmus olur. Apple forumunda var olan arama icin onerilen yol da bu.
  private func reportPushRing(
    _ uuid: UUID,
    fallback: CXCallUpdate,
    completion: @escaping (Error?) -> Void
  ) {
    // Cozulmus ad varsa o korunur; yoksa push'un jenerik yer tutucusu.
    let update = incomingUpdates[uuid] ?? fallback
    let inFlight = incomingReports[uuid] != nil
    Self.trace("push reported; inFlight=\(inFlight)")
    if !inFlight {
      startIncomingReport(uuid, update: update, fromPush: true, completion: completion)
      return
    }
    if let incomingReporter { incomingReporter(uuid, update) { _ in } }
    else { provider?.reportNewIncomingCall(with: uuid, update: update) { _ in } }
    completeOrJoinIncomingReport(uuid, completion: completion)
  }

  private func completeOrJoinIncomingReport(
    _ uuid: UUID, completion: @escaping (Error?) -> Void
  ) {
    if let report = incomingReports[uuid] {
      Self.trace("incoming report joined in-flight")
      report.completions.append(completion)
    } else {
      let error = reportedUuids.contains(uuid) ? nil : answerUnavailable()
      DispatchQueue.main.async { completion(error) }
    }
  }

  private func updateCall(_ uuid: UUID, update: CXCallUpdate) {
    incomingUpdates[uuid] = update
    if let callUpdater { callUpdater(uuid, update) }
    else { provider?.reportCall(with: uuid, updated: update) }
  }

  private func reportCallEnded(_ uuid: UUID, reason: CXCallEndedReason) {
    if let report = incomingReports[uuid] {
      // Wait for the initial report to complete before ending it in CallKit.
      report.cancellationReason = reason
      return
    }
    if let callEndReporter { callEndReporter(uuid, reason) }
    else { provider?.reportCall(with: uuid, endedAt: Date(), reason: reason) }
  }

  /// Devralinan CallKit kimligini Dart'in gercek `callId`'sine tasir; aksi
  /// halde cevapla/reddet eylemleri push'un rastgele kimligiyle Dart'a gider
  /// ve orada karsiligi bulunmaz.
  private func rebind(uuid: UUID, to callId: String) {
    if let old = callIdByUuid[uuid] { uuidByCallId.removeValue(forKey: old) }
    if let stale = uuidByCallId[callId], stale != uuid { forget(uuid: stale) }
    uuidByCallId[callId] = uuid
    callIdByUuid[uuid] = callId
  }

  func reportOutgoing(
    callId: String,
    peerName: String,
    hasVideo: Bool,
    completion: @escaping (Error?) -> Void
  ) {
    initialize()
    let uuid = remember(callId: callId)
    videoByUuid[uuid] = hasVideo
    let handle = CXHandle(type: .generic, value: peerName)
    let action = CXStartCallAction(call: uuid, handle: handle)
    action.isVideo = hasVideo
    requestTransaction(CXTransaction(action: action)) { [weak self] error in
      DispatchQueue.main.async {
        // A rejected start never created a system call. Forget it before Dart
        // runs cleanup, or CXEndCallAction fails with unknownCallUUID as well.
        if error != nil { self?.forget(uuid: uuid) }
        completion(error)
      }
    }
  }

  func setActive(callId: String) {
    guard let uuid = uuidByCallId[callId] else { return }
    provider?.reportOutgoingCall(with: uuid, connectedAt: Date())
  }

  func answer(callId: String, completion: @escaping (Error?) -> Void) {
    guard let uuid = uuidByCallId[callId] else {
      completion(NSError(domain: "SecureChatCallKit", code: 1,
                         userInfo: [NSLocalizedDescriptionKey: "Incoming call is unavailable"]))
      return
    }
    answerCompletions[uuid] = completion
    requestTransaction(CXTransaction(action: CXAnswerCallAction(call: uuid))) { [weak self] error in
      // Transaction acceptance is not completion of the answer action. Dart
      // starts media only after the provider configures the audio session.
      if let error = error {
        DispatchQueue.main.async { self?.completeAnswer(uuid: uuid, error: error) }
      }
    }
  }

  func end(callId: String, missed: Bool = false, completion: @escaping (Error?) -> Void) {
    guard let uuid = uuidByCallId[callId] else {
      completion(nil)
      return
    }
    if missed || (incomingReports[uuid] != nil && !reportedUuids.contains(uuid)) {
      reportCallEnded(uuid, reason: missed ? .unanswered : .remoteEnded)
      forget(uuid: uuid)
      completion(nil)
      return
    }
    requestTransaction(CXTransaction(action: CXEndCallAction(call: uuid))) { [weak self] error in
      DispatchQueue.main.async {
        let nativeError = error as NSError?
        let alreadyEnded = nativeError?.domain == CXErrorDomainRequestTransaction &&
          nativeError?.code == CXErrorCodeRequestTransactionError.Code.unknownCallUUID.rawValue
        if error == nil || alreadyEnded { self?.forget(uuid: uuid) }
        completion(alreadyEnded ? nil : error)
      }
    }
  }

  func providerDidReset(_ provider: CXProvider) {
    // Clear reservations before completing waiters; late callbacks cannot
    // restore a call from the previous provider state.
    let reports = Array(incomingReports.values)
    incomingReports.removeAll()
    incomingUpdates.removeAll()
    proximity.reset()
    isAudioActive = false
    onAudioActive?(false)
    applyEngineAvailability(active: false)
    deactivateAudioSessionIfNeeded(nil)
    videoByUuid.removeAll()
    for (_, action) in pendingAnswerActions { action.fail() }
    pendingAnswerActions.removeAll()
    for uuid in Array(answerCompletions.keys) {
      completeAnswer(uuid: uuid, error: answerUnavailable())
    }
    uuidByCallId.removeAll()
    callIdByUuid.removeAll()
    reportedUuids.removeAll()
    pendingPushUuid = nil
    dartReportedUuid = nil
    pendingPushEndedAt = nil
    reports.forEach { $0.finish(answerUnavailable()) }
  }

  func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
    guard let callId = callIdByUuid[action.callUUID] else {
      action.fail()
      return
    }
    guard configureCallAudio() else {
      action.fail()
      endFailedSystemAnswer(action.callUUID, callId: callId)
      return
    }
    proximity.start(action.callUUID, hasVideo: videoByUuid[action.callUUID] ?? true)
    if answerCompletions[action.callUUID] != nil {
      // Kabul uygulama icinden geldi: Dart'in oturumu zaten var.
      onAction?("answer", callId)
      action.fulfill()
      completeAnswer(uuid: action.callUUID, error: nil)
      return
    }
    // Kabul CallKit ekranindan geldi. Eylem, Dart baglantiyi kurup
    // `confirmNativeCallAnswered` diyene kadar bekler; o sirada iOS arama
    // ekraninda "baglaniyor" gosterir.
    pendingAnswerActions[action.callUUID] = action
    Self.trace("answer parked until the call connects")
    onAction?("answer", callId)
    // CallKit owns the deadline and calls timedOutPerforming if it expires.
  }

  /// Dart oturumu hic olusmazsa calmayi kendiliginden kapatir.
  ///
  /// Baglanti kurulsa bile teklif gelmeyebilir: sunucu 60 saniyeden eski
  /// `sdp_offer`'i bayat sayip atiyor, yani o esikten sonra arama zaten
  /// kurtarilamaz. Bildirilmezse ekran arayan vazgecene kadar calar.
  private func expirePendingPushRing(_ uuid: UUID) {
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.pendingRingTimeout) {
      [weak self] in
      guard let self, self.pendingPushUuid == uuid else { return }
      self.pendingPushUuid = nil
      Self.trace("pending push ring expired without a Dart call")
      self.reportCallEnded(uuid, reason: .failed)
      // Gec gelen teklif bu calmayi yeniden acmasin.
      if self.callIdByUuid[uuid]?.hasPrefix("offer-") != true { self.pendingPushEndedAt = Date() }
      if let callId = self.callIdByUuid[uuid] { self.onAction?("end", callId) }
      self.forget(uuid: uuid)
    }
  }

  /// Sunucunun bayat teklif esigiyle ayni: o esikten sonra beklemek bos.
  static let pendingRingTimeout: TimeInterval = 60

  /// Dart'tan once baslamis, arayani bilinmeyen push calmasini sonlandirir.
  ///
  /// Arayan kapattiginda ya da arayan engelliyse Dart burayi cagiriyor. Uzak
  /// tarafin bitirmesi icin Apple'in belirttigi neden `.remoteEnded`: arama
  /// ekrani oyle kapanir ve kacirilmis arama olarak dogru gorunur.
  func dismissPendingPushCall(_ ref: String? = nil) {
    guard let uuid = pendingPushUuid, ref == nil || callIdByUuid[uuid] == ref || callIdByUuid[uuid]?.hasPrefix("offer-") != true else {
      if let ref, ref.hasPrefix("offer-"), uuidByCallId[ref] == nil {
        endedOffers = endedOffers.filter { Date().timeIntervalSince($0.value.at) < Self.pendingRingTimeout }
        if endedOffers[ref] == nil { endedOffers[ref] = (UUID(), Date()) }
      }
      Self.trace("dismiss requested but no push ring is pending")
      return
    }
    pendingPushUuid = nil
    if callIdByUuid[uuid]?.hasPrefix("offer-") != true { pendingPushEndedAt = Date() }
    Self.trace("pending push ring dismissed as remote ended")
    reportCallEnded(uuid, reason: .remoteEnded)
    forget(uuid: uuid)
  }

  /// Dart'in kabul sonucu. Baglandiysa bekleyen CallKit eylemi tamamlanir;
  /// baglanamadiysa arama "basarisiz" olarak kapatilir, yoksa ekran
  /// "baglaniyor"da takilir ve arayan taraf calmaya devam eder.
  func settleAnswer(callId: String, connected: Bool) {
    guard let uuid = uuidByCallId[callId] else {
      Self.trace("answer outcome for an unknown call; connected=\(connected)")
      return
    }
    Self.trace("answer settled; connected=\(connected)")
    let action = pendingAnswerActions.removeValue(forKey: uuid)
    if connected {
      action?.fulfill()
      completeAnswer(uuid: uuid, error: nil)
      return
    }
    action?.fail()
    completeAnswer(uuid: uuid, error: answerUnavailable())
    reportCallEnded(uuid, reason: .failed)
    forget(uuid: uuid)
  }

  func provider(_ provider: CXProvider, timedOutPerforming action: CXAction) {
    guard let answer = action as? CXAnswerCallAction,
          let callId = callIdByUuid[answer.callUUID] else { return }
    if let pending = pendingAnswerActions[answer.callUUID] {
      guard pending.uuid == answer.uuid else { return }
    } else if answerCompletions[answer.callUUID] == nil { return }
    Self.trace("CallKit answer timed out")
    pendingAnswerActions.removeValue(forKey: answer.callUUID)
    endFailedSystemAnswer(answer.callUUID, callId: callId)
  }

  private func endFailedSystemAnswer(_ uuid: UUID, callId: String) {
    if uuid == pendingPushUuid && !callId.hasPrefix("offer-") {
      pendingPushEndedAt = Date()
    }
    completeAnswer(uuid: uuid, error: answerUnavailable())
    reportCallEnded(uuid, reason: .failed)
    onAction?("end", callId)
    forget(uuid: uuid)
  }

  private func answerUnavailable() -> Error {
    NSError(domain: "SecureChatCallKit", code: 2,
            userInfo: [NSLocalizedDescriptionKey: "Call could not be answered"])
  }

  private func completeAnswer(uuid: UUID, error: Error?) {
    answerCompletions.removeValue(forKey: uuid)?(error)
  }

  func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
    // Dart'in gercek aramasi henuz gelmeden push aramasi reddedildi: bunu
    // isaretle, sonra gelen rapor telefonu yeniden caldirmasin, karsi tarafa
    // reddetme gonderilsin.
    if action.callUUID == pendingPushUuid {
      pendingPushUuid = nil
      if callIdByUuid[action.callUUID]?.hasPrefix("offer-") != true { pendingPushEndedAt = Date() }
    }
    Self.trace("end action; knownToDart=\(callIdByUuid[action.callUUID] != nil)")
    if let callId = callIdByUuid[action.callUUID] { onAction?("end", callId) }
    forget(uuid: action.callUUID)
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
    if let callId = callIdByUuid[action.callUUID] {
      onAction?(action.isMuted ? "mute" : "unmute", callId)
    }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
    guard configureCallAudio() else {
      action.fail()
      if let callId = callIdByUuid[action.callUUID] { onAction?("end", callId) }
      forget(uuid: action.callUUID)
      return
    }
    proximity.start(action.callUUID, hasVideo: action.isVideo)
    provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
    action.fulfill()
  }

  private func configureCallAudio() -> Bool {
    if let audioConfigurator { return audioConfigurator() }
    let audio = RTCAudioSession.sharedInstance()
    audio.lockForConfiguration()
    defer { audio.unlockForConfiguration() }
    do {
      // Configure only; CallKit activates the session at elevated priority.
      try audio.setCategory(.playAndRecord, with: [.allowBluetooth])
      try audio.setMode(.voiceChat)
      return true
    } catch {
      return false
    }
  }

  func attachWebRtcPlugin(_ plugin: FlutterWebRTCPlugin) {
    mainWebRtcPlugin = plugin
  }

  func syncAudioEngineAvailability(completion: @escaping (Bool) -> Void = { _ in }) {
    applyEngineAvailability(active: isAudioActive, completion: completion)
  }

  private func applyEngineAvailability(active: Bool, completion: @escaping (Bool) -> Void = { _ in }) {
    if let engineAvailabilitySetter {
      engineAvailabilitySetter(active, active, completion)
      return
    }
    // Bind strictly to the main engine's plugin (captured in
    // didInitializeImplicitFlutterEngine) so Workmanager's background engine
    // registration can never hijack sharedSingleton(). Dispatch off main
    // because setEngineAvailability blocks on WebRTC's worker thread.
    let plugin = mainWebRtcPlugin
    Self.engineAvailabilityQueue.async {
      guard let adm = plugin?.peerConnectionFactory?.audioDeviceModule else {
        Self.trace(
          "audio engine sync failed; plugin=\(plugin != nil) adm=missing active=\(active)"
        )
        DispatchQueue.main.async { completion(false) }
        return
      }
      let availability = RTCAudioEngineAvailability(
        isInputAvailable: ObjCBool(active),
        isOutputAvailable: ObjCBool(active)
      )
      let status = adm.setEngineAvailability(availability)
      Self.trace(
        "audio engine availability; in=\(active) out=\(active) status=\(status)"
      )
      DispatchQueue.main.async { completion(status == 0) }
    }
  }

  private func deactivateAudioSessionIfNeeded(_ audioSession: AVAudioSession?) {
    guard rtcAudioSessionActivated else { return }
    rtcAudioSessionActivated = false
    let session = audioSession ?? activeAudioSession ?? AVAudioSession.sharedInstance()
    activeAudioSession = nil
    audioSessionLifecycle(false, session)
  }

  func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
    isAudioActive = true
    activeAudioSession = audioSession
    Self.trace("audio session activated; alreadyActivated=\(rtcAudioSessionActivated)")
    if !rtcAudioSessionActivated {
      rtcAudioSessionActivated = true
      audioSessionLifecycle(true, audioSession)
    }
    applyEngineAvailability(active: true)
    proximity.setAudioActive(true)
    onAudioActive?(true)
  }

  func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
    isAudioActive = false
    Self.trace("audio session deactivated; wasActivated=\(rtcAudioSessionActivated)")
    onAudioActive?(false)
    proximity.setAudioActive(false)
    applyEngineAvailability(active: false)
    deactivateAudioSessionIfNeeded(audioSession)
  }

  private func remember(callId: String) -> UUID {
    if let existing = uuidByCallId[callId] { return existing }
    let uuid = UUID()
    uuidByCallId[callId] = uuid
    callIdByUuid[uuid] = callId
    return uuid
  }

  private func forget(uuid: UUID) {
    let report = incomingReports.removeValue(forKey: uuid)
    incomingUpdates.removeValue(forKey: uuid)
    proximity.end(uuid)
    reportedUuids.remove(uuid)
    pendingAnswerActions.removeValue(forKey: uuid)?.fail()
    if uuid == pendingPushUuid { pendingPushUuid = nil }
    if uuid == dartReportedUuid { dartReportedUuid = nil }
    videoByUuid.removeValue(forKey: uuid)
    completeAnswer(uuid: uuid, error: answerUnavailable())
    if let callId = callIdByUuid.removeValue(forKey: uuid) {
      if callId.hasPrefix("offer-") { endedOffers[callId] = (uuid, Date()) }
      uuidByCallId.removeValue(forKey: callId)
    }
    report?.finish(answerUnavailable())
  }
}

/// Davet mesaji gonderilince ya da vazgecilince mesaj ekranini kapatir.
final class SecureChatMessageComposeDelegate: NSObject, MFMessageComposeViewControllerDelegate {
  func messageComposeViewController(
    _ controller: MFMessageComposeViewController,
    didFinishWith result: MessageComposeResult
  ) {
    controller.dismiss(animated: true)
  }
}

/// Yeni kisi ekrani kaydedilince ya da vazgecilince kendini kapatir.
final class SecureChatContactEditorDelegate: NSObject, CNContactViewControllerDelegate {
  func contactViewController(
    _ viewController: CNContactViewController,
    didCompleteWith contact: CNContact?
  ) {
    viewController.navigationController?.dismiss(animated: true)
  }
}
