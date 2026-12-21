import Foundation

/// Only short-lived control markers cross the App Group. Video stays on the socket.
struct BroadcastSession {
  enum State: String { case accepted, live, ended }

  let root: URL
  let id: UUID
  init(root: URL, id: UUID = UUID()) {
    self.root = root
    self.id = id
  }

  static var container: URL? {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "ShareGroup") as? String else { return nil }
    return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
  }

  private var request: URL { root.appendingPathComponent("broadcast-request") }
  private var status: URL { root.appendingPathComponent("broadcast-\(id).state") }
  private var ready: URL { root.appendingPathComponent("broadcast-\(id).ready") }
  var socket: URL { root.appendingPathComponent("rtc_SSFD") }

  private var requestedID: UUID? {
    guard let text = try? String(contentsOf: request, encoding: .utf8) else { return nil }
    return UUID(uuidString: text)
  }

  static func pending(in root: URL) -> BroadcastSession? {
    let probe = BroadcastSession(root: root)
    guard let id = probe.requestedID, probe.isRecent(probe.request, within: 45) else { return nil }
    let session = BroadcastSession(root: root, id: id)
    return session.state == nil ? session : nil
  }

  func requestStart() throws {
    if let previous = requestedID { BroadcastSession(root: root, id: previous).revoke() }
    try id.uuidString.write(to: request, atomically: true, encoding: .utf8)
  }

  var isCurrent: Bool { requestedID == id }
  var socketReady: Bool { FileManager.default.fileExists(atPath: ready.path) }
  var state: State? {
    guard let value = try? String(contentsOf: status, encoding: .utf8) else { return nil }
    return State(rawValue: value)
  }

  func markSocketReady() throws { try Data().write(to: ready, options: .atomic) }

  func publish(_ state: State) throws {
    guard isCurrent else { throw CocoaError(.userCancelled) }
    try state.rawValue.write(to: status, atomically: true, encoding: .utf8)
  }

  func heartbeat() throws {
    try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: status.path)
  }

  var hasHeartbeat: Bool { isRecent(status, within: 8) }

  private func isRecent(_ file: URL, within seconds: TimeInterval) -> Bool {
    guard let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return false }
    return abs(date.timeIntervalSinceNow) < seconds
  }

  func revoke() {
    if isCurrent { try? FileManager.default.removeItem(at: request) }
    try? FileManager.default.removeItem(at: ready)
    try? FileManager.default.removeItem(at: status)
  }
}
