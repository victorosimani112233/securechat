import SwiftUI
import UIKit

// The Flutter engine needs its original Metal view and layer. Only the colour
// used by this mask is hosted in UIKit's secure text canvas.
@MainActor
final class ChatCaptureCover {
  private var host: UIViewController?
  private var users = 0
  private var applicationPinned = false

  func protectApplication(on owner: UIViewController?) {
    guard let owner, owner.viewIfLoaded?.window != nil else { return }
    if let host, host.parent !== owner || host.view.superview !== owner.view {
      removeCover()
      users = 0
      applicationPinned = false
    }
    guard !applicationPinned else { return }
    applicationPinned = acquire(on: owner)
  }

  var isInstalled: Bool { host?.viewIfLoaded?.window != nil }

  func acquire(on owner: UIViewController?) -> Bool {
    guard let owner, let surface = owner.viewIfLoaded,
          surface.window != nil, !surface.bounds.isEmpty else { return false }
    if let host {
      guard host.parent === owner, host.view.superview === surface else { return false }
      users += 1
      return true
    }
    guard let mask = SecureChatMask(frame: surface.bounds) else { return false }
    let controller = UIHostingController(rootView: ChatCaptureCurtain(mask: mask))
    owner.addChild(controller)
    let cover = controller.view!
    cover.isOpaque = false
    cover.backgroundColor = .clear
    cover.isUserInteractionEnabled = false
    cover.accessibilityElementsHidden = true
    cover.frame = surface.bounds
    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    // Flutter can insert a platform view above earlier subviews.
    cover.layer.zPosition = 1
    surface.addSubview(cover)
    controller.didMove(toParent: owner)
    cover.layoutIfNeeded()
    host = controller
    users = 1
    return true
  }

  func release() {
    guard users > (applicationPinned ? 1 : 0) else { return }
    users -= 1
    if users == 0 { removeCover() }
  }

  private func removeCover() {
    guard let host else { return }
    host.willMove(toParent: nil)
    host.view.removeFromSuperview()
    host.removeFromParent()
    self.host = nil
  }
}

private struct SecureChatMask: UIViewRepresentable {
  // Retain the field that configured the canvas for the cover's lifetime.
  let field: UITextField
  let canvas: UIView

  init?(frame: CGRect) {
    let field = UITextField(frame: frame)
    field.isSecureTextEntry = true
    field.setNeedsLayout()
    field.layoutIfNeeded()
    // UIKit's canvas is an implementation detail. If its structure changes,
    // leave the sensitive route at its retry screen.
    guard let canvas = field.subviews.first(where: {
      NSStringFromClass(type(of: $0)).hasSuffix("CanvasView")
    }) else { return nil }
    canvas.removeFromSuperview()
    canvas.backgroundColor = .white
    canvas.isUserInteractionEnabled = false
    self.field = field
    self.canvas = canvas
  }

  func makeUIView(context: Context) -> UIView { canvas }
  func updateUIView(_ view: UIView, context: Context) {}
}

private struct ChatCaptureCurtain: View {
  let mask: SecureChatMask

  var body: some View {
    // The white secure surface makes the curtain transparent on the phone.
    // If capture omits that surface (or blacks it out), the inverted mask is
    // opaque across the route, including its safe-area insets.
    Color.black.mask(
      ZStack {
        Color.black
        GeometryReader { bounds in
          mask.frame(width: bounds.size.width, height: bounds.size.height)
        }
      }
      .compositingGroup()
      .colorInvert()
      .luminanceToAlpha()
    )
    .ignoresSafeArea()
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}
