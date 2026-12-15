import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
  private let message = UILabel()
  private let save = UIButton(type: .system)
  private let cancel = UIButton(type: .system)
  private var importing = false
  private var saved = false
  private let files = FileManager.default

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    let title = UILabel()
    title.text = "ELÇİM"
    title.font = .preferredFont(forTextStyle: .title1)
    message.numberOfLines = 0
    message.text = NSLocalizedString("explanation", comment: "")
    save.setTitle(NSLocalizedString("save", comment: ""), for: .normal)
    cancel.setTitle(NSLocalizedString("cancel", comment: ""), for: .normal)
    save.addTarget(self, action: #selector(saveSelection), for: .touchUpInside)
    cancel.addTarget(self, action: #selector(close), for: .touchUpInside)
    let stack = UIStackView(arrangedSubviews: [title, message, save, cancel])
    stack.spacing = 16
    stack.axis = .vertical
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
      stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor)
    ])
  }

  @objc private func close() {
    if saved {
      extensionContext?.completeRequest(returningItems: nil)
    } else {
      extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }
  }

  @objc private func saveSelection() {
    guard !importing, !saved else { return }
    let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
      .flatMap { $0.attachments ?? [] }
    guard (1...10).contains(providers.count) else { showError(); return }
    importing = true
    save.isEnabled = false
    cancel.isEnabled = false
    isModalInPresentation = true
    message.text = NSLocalizedString("saving", comment: "")
    Task {
      do {
        try await stage(providers)
        saved = true
        save.isHidden = true
        cancel.setTitle(NSLocalizedString("done", comment: ""), for: .normal)
        message.text = NSLocalizedString("saved", comment: "")
      } catch {
        showError()
      }
      importing = false
      cancel.isEnabled = true
      isModalInPresentation = false
    }
  }

  private func showError() {
    save.isEnabled = true
    message.text = NSLocalizedString("error", comment: "")
  }

  private func stage(_ providers: [NSItemProvider]) async throws {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "ShareGroup") as? String,
          let container = files.containerURL(forSecurityApplicationGroupIdentifier: group)
    else { throw CocoaError(.fileWriteNoPermission) }
    let root = container.appendingPathComponent("Library/Caches/share-inbox", isDirectory: true)
    try await Self.stage(providers, in: root)
  }

  static func stage(_ providers: [NSItemProvider], in root: URL) async throws {
    guard (1...10).contains(providers.count) else { throw CocoaError(.fileReadTooLarge) }
    let files = FileManager.default
    let maxFile = 100 * 1024 * 1024
    let id = UUID().uuidString
    let tmp = root.appendingPathComponent("partial-" + id)
    try files.createDirectory(at: tmp, withIntermediateDirectories: true,
                              attributes: [.protectionKey: FileProtectionType.complete])
    defer { try? files.removeItem(at: tmp) }
    var metadata = [[String: String]]()
    var remaining = 2 * maxFile
    for (index, provider) in providers.enumerated() {
      let (name, mime, size) = try await Self.copyItem(provider, to: tmp.appendingPathComponent(String(index)),
                                                       limit: min(remaining, maxFile))
      remaining -= size
      metadata.append(["name": name, "mime": mime])
    }
    try JSONSerialization.data(withJSONObject: metadata)
      .write(to: tmp.appendingPathComponent("items.json"), options: [.atomic, .completeFileProtection])
    try files.moveItem(at: tmp, to: root.appendingPathComponent("ready-" + id))
  }

  // NSItemProvider's temporary URL expires as soon as its completion returns.
  private static func copyItem(_ provider: NSItemProvider, to destination: URL, limit: Int)
    async throws -> (String, String, Int) {
    let type = provider.registeredTypeIdentifiers.compactMap { UTType($0) }.first {
      $0.conforms(to: .data) && !$0.conforms(to: .url) && !$0.conforms(to: .directory)
    }
    return try await withCheckedThrowingContinuation { continuation in
      let copy: (URL?, Error?) -> Void = { url, error in
        do {
          if let error = error { throw error }
          guard let url = url, url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
          guard info.isRegularFile == true, info.isSymbolicLink != true,
                let size = info.fileSize, size <= limit else { throw CocoaError(.fileReadTooLarge) }
          try FileManager.default.copyItem(at: url, to: destination)
          try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete],
                                                ofItemAtPath: destination.path)
          let actual = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize
          guard actual == size else { throw CocoaError(.fileReadCorruptFile) }
          var name = provider.suggestedName ?? url.lastPathComponent
          if name.isEmpty { name = "file" }
          if (name as NSString).pathExtension.isEmpty, let ext = type?.preferredFilenameExtension {
            name += "." + ext
          }
          let mime = type?.preferredMIMEType ?? UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? ""
          continuation.resume(returning: (String(name.prefix(255)), mime, size))
        } catch { continuation.resume(throwing: error) }
      }
      if let type = type {
        provider.loadFileRepresentation(forTypeIdentifier: type.identifier, completionHandler: copy)
      } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
          let url = (item as? URL) ?? (item as? Data).flatMap {
            URL(dataRepresentation: $0, relativeTo: nil)
          }
          copy(url, error)
        }
      } else {
        continuation.resume(throwing: CocoaError(.fileReadUnknown))
      }
    }
  }
}
