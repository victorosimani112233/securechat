import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
  override func didReceive(_ request: UNNotificationRequest,
                           withContentHandler finish: @escaping (UNNotificationContent) -> Void) {
    guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
      finish(request.content)
      return
    }
    let choice = SoundPolicy.read()?.sound(for: content.userInfo["es"] as? String) ?? "silent"
    switch choice {
    case "silent": content.sound = nil
    case "system": content.sound = .default
    case "chime", "bell", "tap", "warm", "soft", "melody", "flow", "sparkle", "beep", "ding":
      content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: "elcim_\(choice).wav"))
    default: content.sound = .default
    }
    finish(content)
  }
}
