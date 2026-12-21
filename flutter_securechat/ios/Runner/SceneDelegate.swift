import Flutter
import UIKit
import app_links

class SceneDelegate: FlutterSceneDelegate {
  private static var pending: String?
  private static var shortcuts: FlutterMethodChannel?

  static func registerShortcuts(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.elcim/shortcuts", binaryMessenger: messenger)
    shortcuts = channel
    channel.setMethodCallHandler { call, result in
      guard call.method == "consume" else { result(FlutterMethodNotImplemented); return }
      let action = pending
      pending = nil
      result(action)
    }
  }

  private func accept(_ item: UIApplicationShortcutItem) -> Bool {
    guard ["com.elcim.chat", "com.elcim.notes", "com.elcim.calls"].contains(item.type) else { return false }
    Self.pending = String(item.type.dropFirst("com.elcim.".count))
    Self.shortcuts?.invokeMethod("available", arguments: nil)
    return true
  }

  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
                      options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    (UIApplication.shared.delegate as? AppDelegate)?.updateCaptureCover(scene: scene as? UIWindowScene)
    if let item = connectionOptions.shortcutItem { _ = accept(item) }
    if let link = connectionOptions.urlContexts.first?.url, link.scheme == "elcim" {
      AppLinks.shared.handleLink(url: link)
    }
  }

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    if let link = contexts.first?.url, link.scheme == "elcim" {
      AppLinks.shared.handleLink(url: link)
    } else {
      super.scene(scene, openURLContexts: contexts)
    }
  }

  override func windowScene(_ windowScene: UIWindowScene,
                            performActionFor shortcutItem: UIApplicationShortcutItem,
                            completionHandler: @escaping (Bool) -> Void) {
    completionHandler(accept(shortcutItem))
  }
}
