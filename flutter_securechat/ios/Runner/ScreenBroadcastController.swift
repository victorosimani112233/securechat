import Flutter
import ReplayKit
import UIKit

@MainActor
final class ScreenBroadcastController: NSObject {
  private var session: BroadcastSession?
  private var attempt: Int?
  private var panel: BroadcastPanel?
  private var timer: Timer?
  private var deadline: TimeInterval = 0
  private var permission: FlutterResult?
  private var connected: FlutterResult?
  private var ended: FlutterResult?
  var onClose: (() -> Void)?

  func covers(_ window: UIWindow) -> Bool {
    guard let panel, panel.superview === window else { return false }
    window.bringSubviewToFront(panel)
    return true
  }

  func begin(_ id: Int, in window: UIWindow?, result: @escaping FlutterResult) {
    guard session == nil, let window, window.windowScene?.activationState == .foregroundActive,
          !window.screen.isCaptured, let root = BroadcastSession.container,
          let bundle = Bundle.main.object(forInfoDictionaryKey: "RTCScreenSharingExtension") as? String
    else { return result(failure()) }
    let request = BroadcastSession(root: root)
    let cover = BroadcastPanel(frame: window.bounds, bundle: bundle)
    cover.stop.addTarget(self, action: #selector(stop), for: .touchUpInside)
    window.endEditing(true)
    window.addSubview(cover)
    panel = cover
    session = request
    attempt = id
    permission = result
    do { try request.requestStart() } catch { return close(failed: true) }
    deadline = ProcessInfo.processInfo.systemUptime + 45
    timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      DispatchQueue.main.async { self?.poll() }
    }
  }

  func connect(_ id: Int, result: @escaping FlutterResult) {
    guard attempt == id, let session, permission == nil, connected == nil else { return result(false) }
    connected = result
    do { try session.markSocketReady() } catch { close(failed: true) }
  }

  func waitForEnd(_ id: Int, result: @escaping FlutterResult) {
    guard attempt == id, ended == nil else { return result(nil) }
    ended = result
  }

  func cancel(_ id: Int) {
    if attempt == id { stop() }
  }

  @objc private func stop() { close(failed: false) }

  private func poll() {
    guard let session else { return }
    let state = session.state
    let now = ProcessInfo.processInfo.systemUptime
    if !session.isCurrent || state == .ended { return close(failed: connected != nil) }
    if state == .accepted, let permission {
      self.permission = nil
      deadline = now + 10
      panel?.showSharing()
      permission(true)
    } else if state == .live {
      if !session.hasHeartbeat { return close(failed: true) }
      let reply = connected
      connected = nil
      reply?(true)
    } else if now >= deadline {
      close(failed: permission == nil)
    }
  }

  private func failure() -> FlutterError {
    FlutterError(code: "screen-broadcast", message: "ReplayKit unavailable", details: nil)
  }

  private func close(failed: Bool) {
    timer?.invalidate()
    timer = nil
    session?.revoke()
    session = nil
    attempt = nil
    panel?.removeFromSuperview()
    panel = nil
    onClose?()
    let replies = [permission, connected]
    let finish = ended
    permission = nil
    connected = nil
    ended = nil
    for reply in replies.compactMap({ $0 }) {
      if failed { reply(failure()) } else { reply(false) }
    }
    finish?(nil)
  }
}

/// This view covers the entire Flutter surface, including during app switching.
private final class BroadcastPanel: UIView {
  let stop = UIButton(type: .system)
  private let message = UILabel()
  private let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))

  init(frame: CGRect, bundle: String) {
    super.init(frame: frame)
    backgroundColor = .black
    autoresizingMask = [.flexibleWidth, .flexibleHeight]
    accessibilityViewIsModal = true
    message.textColor = .white
    message.textAlignment = .center
    message.numberOfLines = 0
    message.font = .preferredFont(forTextStyle: .body)
    message.adjustsFontForContentSizeCategory = true
    message.text = text("broadcast_prompt")
    picker.preferredExtension = bundle
    picker.showsMicrophoneButton = false
    picker.backgroundColor = .white
    picker.layer.cornerRadius = 16
    picker.tintColor = .black
    stop.configuration = .filled()
    stop.setTitle(text("broadcast_cancel"), for: .normal)
    let stack = UIStackView(arrangedSubviews: [message, picker, stop])
    stack.axis = .vertical
    stack.spacing = 22
    stack.alignment = .center
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    let pickerHeight = picker.heightAnchor.constraint(equalToConstant: 60)
    // UIStackView collapses the picker once ReplayKit has started.
    pickerHeight.priority = UILayoutPriority(999)
    NSLayoutConstraint.activate([
      pickerHeight,
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      stack.widthAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.widthAnchor, constant: -48),
      stack.widthAnchor.constraint(lessThanOrEqualToConstant: 400),
      picker.widthAnchor.constraint(equalToConstant: 60),
      stop.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
    ])
  }

  required init?(coder: NSCoder) { fatalError() }

  func showSharing() {
    picker.isHidden = true
    message.text = text("broadcast_active")
    stop.setTitle(text("broadcast_stop"), for: .normal)
  }

  private func text(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: nil, table: "InfoPlist")
  }
}
