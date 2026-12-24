import MagicPadCore
import UserNotifications

/// The notification that says MagicPad has been updated.
final class UpdateNotification: NSObject, UNUserNotificationCenterDelegate {
    /// Asks for permission the first time. False if the user doesn't want notifications from MagicPad.
    func show(_ version: Version) async -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        guard (try? await center.requestAuthorization(options: .alert)) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = "MagicPad Is Updated"
        content.body = "You now have \(version)."
        let request = UNNotificationRequest(identifier: "updated", content: content, trigger: nil)
        return (try? await center.add(request)) != nil
    }

    /// Without this, macOS hides it while MagicPad is the active app.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
