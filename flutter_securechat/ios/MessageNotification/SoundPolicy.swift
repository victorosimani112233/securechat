import CryptoKit
import Foundation
import Security

struct SoundPolicy: Codable {
  let global: String
  let peers: [String: String]
  let groups: [String: String]
  let key: Data

  // A separate access group contains only this policy and its single-purpose
  // hint key. The extension cannot read the application's default Keychain.
  private static func query() throws -> [String: Any] {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "SoundPolicyAccessGroup") as? String,
          !group.isEmpty else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecParam)) }
    return [kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrService as String: "elcim.notification-sound.v1",
            kSecAttrAccount as String: "policy"]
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
    guard let hint = hint, let bytes = Data(base64Encoded: hint), bytes.count == 124,
          let box = try? AES.GCM.SealedBox(combined: bytes),
          let plain = try? AES.GCM.open(box, using: SymmetricKey(data: key)),
          plain.count == 96 else {
      // Without an authenticated route, never make a potentially muted alert audible.
      let muted = (Array(peers.values) + Array(groups.values)).contains { $0.hasPrefix("mute/") || $0 == "silent" }
      return muted ? "silent" : global
    }
    let peer = Data(plain.prefix(32)).base64EncodedString()
    let nonce = Data(plain.dropFirst(32).prefix(32))
    let tag = Data(plain.suffix(32))
    if tag == Data(repeating: 0, count: 32),
       groups.values.contains(where: { $0.hasPrefix("mute/") || $0 == "silent" }) { return "silent" }
    for (encoded, choice) in groups {
      guard let raw = Data(base64Encoded: encoded) else { continue }
      let key = SymmetricKey(data: raw)
      for flag: UInt8 in [0, 1] {
        if HMAC<SHA256>.isValidAuthenticationCode(tag, authenticating: Data([flag]) + nonce, using: key) {
          return resolve(choice, mention: flag == 1)
        }
      }
    }
    return resolve(peers[peer] ?? "", mention: false)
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
