import CoreImage
import Darwin
import ReplayKit

final class SampleHandler: RPBroadcastSampleHandler {
  private let queue = DispatchQueue(label: "com.elcim.app.broadcast")
  private let context = CIContext(options: [.cacheIntermediates: false])
  private let colorSpace = CGColorSpaceCreateDeviceRGB()
  private var session: BroadcastSession?
  private var watchdog: DispatchSourceTimer?
  private var socket: Int32 = -1
  private var lastFrame: TimeInterval = 0
  private var deadline: TimeInterval = 0

  override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
    queue.sync {
      guard let root = BroadcastSession.container, let request = BroadcastSession.pending(in: root)
      else { return finish() }
      session = request
      do { try request.publish(.accepted) } catch { return finish() }
      deadline = ProcessInfo.processInfo.systemUptime + 12
      let timer = DispatchSource.makeTimerSource(queue: queue)
      timer.schedule(deadline: .now() + 1, repeating: 1)
      timer.setEventHandler { [weak self] in self?.checkSession() }
      watchdog = timer
      timer.resume()
    }
  }

  private func checkSession() {
    guard let session, session.isCurrent,
          socket >= 0 || ProcessInfo.processInfo.systemUptime < deadline else { return finish() }
    // Also end a paused or static broadcast if the call process disappeared.
    if socket >= 0 {
      var byte: UInt8 = 0
      let read = Darwin.recv(socket, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
      if read == 0 || (read < 0 && errno != EAGAIN && errno != EINTR) { return finish() }
    }
    do { try session.heartbeat() } catch { finish() }
  }

  override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
    // ReplayKit owns this buffer until the callback returns. Never enqueue frames.
    guard sampleBufferType == .video else { return }
    queue.sync {
      let now = ProcessInfo.processInfo.systemUptime
      guard let session, now - lastFrame >= 1.0 / 12 else { return }
      lastFrame = now
      guard session.isCurrent else { return finish() }
      let first = socket < 0
      if first {
        guard session.socketReady else { return }
        socket = openSocket(to: session.socket.path)
        guard socket >= 0 else { return }
      }
      guard let frame = encode(sampleBuffer) else { return finish() }
      guard session.isCurrent, writeFrame(frame) else { return finish() }
      if first {
        do { try session.publish(.live) } catch { finish() }
      }
    }
  }

  // flutter_webrtc's FlutterSocketConnectionFrameReader expects a JPEG in an HTTP response.
  private func encode(_ sample: CMSampleBuffer) -> Data? {
    guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return nil }
    let source = CIImage(cvPixelBuffer: buffer)
    let size = source.extent.size
    let scale = min(1, 1280 / max(size.width, size.height))
    let width = Int(size.width * scale) & ~1
    let height = Int(size.height * scale) & ~1
    guard width > 0, height > 0 else { return nil }
    let image = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
      .cropped(to: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
    guard var jpeg = context.jpegRepresentation(of: image, colorSpace: colorSpace, options: [:]) else { return nil }
    // The receiver reads 10 KiB before parsing Content-Length. Keep a second
    // small frame out of that read by padding after the JPEG end marker.
    if jpeg.count < 10 * 1024 { jpeg.append(Data(count: 10 * 1024 - jpeg.count)) }
    let orientation = CMGetAttachment(sample, key: RPVideoSampleOrientationKey as CFString,
                                      attachmentModeOut: nil) as? NSNumber
    let headers = ["HTTP/1.1 200 OK", "Content-Length: \(jpeg.count)", "Buffer-Width: \(width)",
                   "Buffer-Height: \(height)", "Buffer-Orientation: \(orientation?.intValue ?? 1)", "", ""]
    var frame = Data(headers.joined(separator: "\r\n").utf8)
    frame.append(jpeg)
    return frame
  }

  private func openSocket(to path: String) -> Int32 {
    var address = sockaddr_un()
    let bytes = Array(path.utf8) + [0]
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return -1 }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return -1 }
    var enabled: Int32 = 1
    var timeout = timeval(tv_sec: 0, tv_usec: 300_000)
    guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0,
          setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
          withUnsafePointer(to: &address, { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
              Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
          }) == 0 else {
      Darwin.close(fd)
      return -1
    }
    return fd
  }

  private func writeFrame(_ frame: Data) -> Bool {
    frame.withUnsafeBytes { bytes in
      guard let base = bytes.baseAddress else { return false }
      var offset = 0
      while offset < bytes.count {
        let written = Darwin.send(socket, base.advanced(by: offset), bytes.count - offset, 0)
        if written < 0 && errno == EINTR { continue }
        guard written > 0 else { return false }
        offset += written
      }
      return true
    }
  }

  override func broadcastFinished() { queue.sync { closeSession() } }

  private func closeSession() {
    watchdog?.cancel()
    watchdog = nil
    if socket >= 0 { Darwin.close(socket) }
    socket = -1
    try? session?.publish(.ended)
    session = nil
  }

  private func finish() {
    closeSession()
    DispatchQueue.main.async { [weak self] in
      let message: String
      switch Locale.preferredLanguages.first?.prefix(2) {
      case "tr": message = "ELÇİM ekran paylaşımı sona erdi."
      case "ar": message = "انتهت مشاركة الشاشة في ELÇİM."
      case "de": message = "Die ELÇİM-Bildschirmfreigabe wurde beendet."
      default: message = "ELÇİM screen sharing ended."
      }
      self?.finishBroadcastWithError(NSError(domain: "com.elcim.app.broadcast", code: 1,
                                             userInfo: [NSLocalizedDescriptionKey: message]))
    }
  }
}
