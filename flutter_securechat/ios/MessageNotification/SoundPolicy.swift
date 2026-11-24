import CryptoKit
import Foundation
import Security

struct AlertExtensionReceipt: Codable, Equatable {
  let event: String
  let audible: Bool
  let timestamp: Int
}

struct AlertDecision: Equatable {
  let sound: String
  let suppress: Bool
}

struct SoundPolicy: Codable {
  let global: String
  let peers: [String: String]
  let groups: [String: String]
  let blockedPeers: [String]
  let key: Data
  let badgeOwner: String?
  let readReferenceKey: Data?

  init(
    global: String,
    peers: [String: String],
    groups: [String: String],
    blockedPeers: [String] = [],
    key: Data, badgeOwner: String? = nil, readReferenceKey: Data? = nil
  ) {
    self.global = global
    self.peers = peers
    self.groups = groups
    self.blockedPeers = blockedPeers
    self.badgeOwner = badgeOwner
    self.readReferenceKey = readReferenceKey
    self.key = key
  }

  private enum CodingKeys: String, CodingKey {
    case global, peers, groups, blockedPeers, key, badgeOwner, readReferenceKey
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    global = try container.decode(String.self, forKey: .global)
    peers = try container.decode([String: String].self, forKey: .peers)
    groups = try container.decode([String: String].self, forKey: .groups)
    blockedPeers = try container.decodeIfPresent([String].self, forKey: .blockedPeers) ?? []
    badgeOwner = try container.decodeIfPresent(String.self, forKey: .badgeOwner)
    readReferenceKey = try container.decodeIfPresent(Data.self, forKey: .readReferenceKey)
    key = try container.decode(Data.self, forKey: .key)
  }

  static let maxAlertReceipts = 16
  private static let eventPattern = #"^[A-Za-z0-9_-]{22}$"#

  // A separate access group contains only this policy and its single-purpose
  // hint key. The extension cannot read the application's default Keychain.
  private static func query(account: String = "policy") throws -> [String: Any] {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "SoundPolicyAccessGroup") as? String,
          !group.isEmpty else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecParam)) }
    return [kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrService as String: "elcim.notification-sound.v1",
            kSecAttrAccount as String: account]
  }

  static func sanitizedAlertEvent(_ raw: String?) -> String {
    guard let raw = raw, raw.range(of: eventPattern, options: .regularExpression) != nil else {
      return "untagged"
    }
    return raw
  }

  static func appendAlertReceipt(
    to existing: [AlertExtensionReceipt],
    event: String?,
    choice: String,
    timestamp: Int = Int(Date().timeIntervalSince1970)
  ) -> [AlertExtensionReceipt] {
    let next = AlertExtensionReceipt(
      event: sanitizedAlertEvent(event),
      audible: choice != "silent",
      timestamp: timestamp
    )
    return Array((existing + [next]).suffix(maxAlertReceipts))
  }

  static func readAlertReceipts() -> [AlertExtensionReceipt] {
    guard var query = try? Self.query(account: "alert-receipts") else { return [] }
    query[kSecReturnData as String] = true
    var value: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
          let bytes = value as? Data,
          let items = try? PropertyListDecoder().decode([AlertExtensionReceipt].self, from: bytes) else {
      return []
    }
    return items
  }

  static func recordAlertReceipt(event: String?, choice: String) {
    guard let query = try? Self.query(account: "alert-receipts") else { return }
    let updated = appendAlertReceipt(to: readAlertReceipts(), event: event, choice: choice)
    guard let data = try? PropertyListEncoder().encode(updated) else { return }
    let values: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    ]
    var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
    }
    _ = status
  }

  static func clearAlertReceipts() {
    guard let query = try? Self.query(account: "alert-receipts") else { return }
    SecItemDelete(query as CFDictionary)
  }

  static func read() -> SoundPolicy? {
    guard var query = try? Self.query() else { return nil }
    query[kSecReturnData as String] = true
    var value: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
          let bytes = value as? Data else { return nil }
    return try? PropertyListDecoder().decode(Self.self, from: bytes)
  }

  func save() throws {
    let data = try PropertyListEncoder().encode(self)
    let query = try Self.query()
    let values: [String: Any] = [kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
    var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
  }

  func sound(for hint: String?) -> String {
    decision(for: hint).sound
  }

  func decision(for hint: String?) -> AlertDecision {
    guard let hint = hint, let bytes = Data(base64Encoded: hint), bytes.count == 124,
          let box = try? AES.GCM.SealedBox(combined: bytes),
          let plain = try? AES.GCM.open(box, using: SymmetricKey(data: key)),
          plain.count == 96 else {
      // Without an authenticated route, never make a potentially muted/blocked alert audible.
      let muted = !blockedPeers.isEmpty ||
        (Array(peers.values) + Array(groups.values)).contains { $0.hasPrefix("mute/") || $0 == "silent" }
      return AlertDecision(sound: muted ? "silent" : global, suppress: false)
    }
    let peer = Data(plain.prefix(32)).base64EncodedString()
    if blockedPeers.contains(peer) {
      return AlertDecision(sound: "silent", suppress: true)
    }
    let nonce = Data(plain.dropFirst(32).prefix(32))
    let tag = Data(plain.suffix(32))
    if tag == Data(repeating: 0, count: 32),
       groups.values.contains(where: { $0.hasPrefix("mute/") || $0 == "silent" }) {
      return AlertDecision(sound: "silent", suppress: false)
    }
    for (encoded, choice) in groups {
      guard let raw = Data(base64Encoded: encoded) else { continue }
      let key = SymmetricKey(data: raw)
      for flag: UInt8 in [0, 1] {
        if HMAC<SHA256>.isValidAuthenticationCode(tag, authenticating: Data([flag]) + nonce, using: key) {
          return AlertDecision(sound: resolve(choice, mention: flag == 1), suppress: false)
        }
      }
    }
    return AlertDecision(sound: resolve(peers[peer] ?? "", mention: false), suppress: false)
  }

  private func resolve(_ choice: String, mention: Bool) -> String {
    if choice.hasPrefix("mute/") {
      if !mention { return "silent" }
      let sound = String(choice.dropFirst(5))
      return sound.isEmpty ? global : sound
    }
    return choice.isEmpty ? global : choice
  }
}

// A receipt is a random transport identifier. The extension only sees a
// purpose-specific key for these identifiers and never opens the message store.
struct IconBadgeState: Codable, Equatable {
  var owner: String?
  var asOf: Int64 = 0
  var local = 0
  var known = Set<String>()
  var pending = [String: TimeInterval]()
  var count: Int { local + pending.count }

  mutating func reconcile(owner: String?, count: Int, known: Set<String>, asOf: Int64) {
    // The foreground and background engines can finish IPC in a different order.
    if asOf < self.asOf && self.asOf - asOf < 60_000_000 { return }
    self.asOf = asOf
    if self.owner != owner || owner == nil { pending.removeAll() }
    self.owner = owner
    self.local = owner == nil ? 0 : max(0, count)
    self.known = owner == nil ? [] : known
    pending = pending.filter { !known.contains($0.key) && $0.value > Double(asOf) / 1_000_000 - 7200 }
  }

  mutating func receive(owner: String, receipt: String, now: TimeInterval) {
    guard self.owner == owner, !known.contains(receipt), pending[receipt] == nil else { return }
    pending[receipt] = now
  }
}

extension SoundPolicy {
  static func receiptDigest(_ token: String) -> String {
    Data(SHA256.hash(data: Data(token.utf8)).prefix(16)).base64EncodedString()
  }

  func badgeForMessage(_ reference: Any?) -> Int? {
    guard let owner = badgeOwner, let key = readReferenceKey,
          let value = reference as? String, let bytes = Data(base64Encoded: value), bytes.count == 60,
          let box = try? AES.GCM.SealedBox(combined: bytes),
          let token = try? AES.GCM.open(box, using: SymmetricKey(data: key)), token.count == 32 else { return nil }
    let encoded = token.base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    return try? Self.updateBadge { state, now in
      state.receive(owner: owner, receipt: Self.receiptDigest(encoded), now: now)
    }
  }

  // The extension and Runner can update at the same time. The revision is part
  // of the Keychain update predicate so a competing update cannot be lost.
  static func updateBadge(_ change: (inout IconBadgeState, TimeInterval) -> Void) throws -> Int {
    let item = try query(account: "icon-badge-v1")
    var read = item
    read[kSecReturnAttributes as String] = true
    read[kSecReturnData as String] = true
    for _ in 0..<8 {
      var raw: CFTypeRef?
      let status = SecItemCopyMatching(read as CFDictionary, &raw)
      var match = item
      var state = IconBadgeState()
      if status == errSecSuccess {
        guard let attrs = raw as? [String: Any], let data = attrs[kSecValueData as String] as? Data,
              let revision = attrs[kSecAttrGeneric as String] as? Data else {
          throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecDecode))
        }
        state = try PropertyListDecoder().decode(IconBadgeState.self, from: data)
        match[kSecAttrGeneric as String] = revision
      } else if status != errSecItemNotFound {
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
      }
      let previous = state
      let now = Date().timeIntervalSince1970
      change(&state, now)
      if state == previous { return state.count }
      let values: [String: Any] = [
        kSecValueData as String: try PropertyListEncoder().encode(state),
        kSecAttrGeneric as String: Data(UUID().uuidString.utf8),
        kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      ]
      let written = status == errSecItemNotFound
        ? SecItemAdd(item.merging(values) { _, new in new } as CFDictionary, nil)
        : SecItemUpdate(match as CFDictionary, values as CFDictionary)
      if written == errSecSuccess { return state.count }
      if written != errSecItemNotFound && written != errSecDuplicateItem {
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(written))
      }
    }
    throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecNotAvailable))
  }
}
