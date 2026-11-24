import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
  override func didReceive(_ request: UNNotificationRequest,
                           withContentHandler finish: @escaping (UNNotificationContent) -> Void) {
    guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
      finish(request.content)
      return
    }
    let policy = SoundPolicy.read()
    let decision = policy?.decision(for: content.userInfo["es"] as? String)
      ?? AlertDecision(sound: "silent", suppress: false)
    SoundPolicy.recordAlertReceipt(event: content.userInfo["eid"] as? String, choice: decision.sound)
    if decision.suppress {
      // Apple'in `com.apple.developer.usernotifications.filtering` yetkisi
      // onaylanip etkinlestirildiginde bildirim ekrana hic dusmeden dusurulur.
      if Bundle.main.object(forInfoDictionaryKey: "SupportsNotificationFiltering") as? Bool == true {
        finish(UNNotificationContent())
        return
      }
      // Yetki oncesi: ses/titresim/banner/ekran uyandirma kapali kalir.
      content.sound = nil
      if #available(iOSApplicationExtension 15.0, *) {
        content.interruptionLevel = .passive
      }
      finish(content)
      return
    }
    if let badge = policy?.badgeForMessage(content.userInfo["er"]) {
      content.badge = NSNumber(value: badge)
    }
    switch decision.sound {
    case "silent": content.sound = nil
    case "system": content.sound = .default
    case "chime", "bell", "tap", "warm", "soft", "melody", "flow", "sparkle", "beep", "ding":
      content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: "elcim_\(decision.sound).wav"))
    default: content.sound = .default
    }
    finish(content)
  }
}
