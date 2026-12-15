import UniformTypeIdentifiers
import UIKit
import XCTest

final class ShareImportTests: XCTestCase {
  func testEmbeddedExtensionMatchesPhotosAndDocumentsInTheShareSheet() throws {
    let plugins = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
    let bundle = try XCTUnwrap(Bundle(url: plugins.appendingPathComponent("ShareExtension.appex")))
    let definition = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any])
    let attributes = try XCTUnwrap(definition["NSExtensionAttributes"] as? [String: Any])
    let rule = try XCTUnwrap(attributes["NSExtensionActivationRule"] as? String)
    let predicate = NSPredicate(format: rule)
    func matches(_ types: [[String]]) -> Bool {
      let attachments = types.map { ["registeredTypeIdentifiers": $0] }
      return predicate.evaluate(with: ["extensionItems": [["attachments": attachments]]])
    }
    XCTAssertTrue(matches([[UTType.png.identifier], [UTType.pdf.identifier]]))
    XCTAssertTrue(matches([[UTType.fileURL.identifier]]))
    XCTAssertTrue(matches([[UTType.url.identifier, UTType.jpeg.identifier]]))
    XCTAssertFalse(matches([[UTType.url.identifier]]))
    XCTAssertFalse(matches(Array(repeating: [UTType.png.identifier], count: 11)))
  }

  @MainActor
  func testProviderCopiesAreOrderedAndPartialImportsAreDiscarded() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let inbox = root.appendingPathComponent("inbox")
    let providers = try [UTType.pdf, UTType.png].enumerated().map { index, type in
      let file = root.appendingPathComponent("fixture").appendingPathExtension(type.preferredFilenameExtension!)
      try Data([UInt8(index)]).write(to: file)
      let provider = NSItemProvider()
      provider.suggestedName = file.lastPathComponent
      provider.registerFileRepresentation(forTypeIdentifier: type.identifier,
                                          fileOptions: [], visibility: .all) { completion in
        completion(file, false, nil)
        return nil
      }
      return provider
    }
    try await ShareViewController.stage(providers, in: inbox)
    let batches = try files.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)
    XCTAssertEqual(batches.count, 1)
    let batch = try XCTUnwrap(batches.first)
    XCTAssertTrue(batch.lastPathComponent.hasPrefix("ready-"))
    let data = try Data(contentsOf: batch.appendingPathComponent("items.json"))
    let items = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: String]])
    XCTAssertEqual(items.compactMap { $0["mime"] }, ["application/pdf", "image/png"])
    for index in providers.indices {
      XCTAssertEqual(try Data(contentsOf: batch.appendingPathComponent(String(index))), Data([UInt8(index)]))
    }
    do {
      try await ShareViewController.stage([providers[0], NSItemProvider()], in: inbox)
      XCTFail("An unreadable item must not publish half a selection")
    } catch {
      XCTAssertEqual(try files.contentsOfDirectory(atPath: inbox.path), [batch.lastPathComponent])
    }
  }
}
