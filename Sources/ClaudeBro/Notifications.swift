import AppKit
import UserNotifications

/// Native macOS notifications. Requires the app to run from a signed `.app`
/// bundle — `build.sh` ad-hoc signs it, which is enough for UNUserNotificationCenter.
@MainActor
final class NotificationCenterBridge: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationCenterBridge()

    private var authorized = false
    private var center: UNUserNotificationCenter? {
        guard Bundle.main.bundleIdentifier != nil else { return nil }
        return UNUserNotificationCenter.current()
    }

    /// Called when the user clicks a notification.
    var onActivate: (() -> Void)?

    func requestAuthorization() {
        guard let center else { return }
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            Task { @MainActor in self?.authorized = granted }
        }
    }

    func post(title: String, body: String, isError: Bool) {
        guard authorized, let center else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = isError ? .defaultCritical : .default

        center.add(UNNotificationRequest(identifier: UUID().uuidString,
                                         content: content,
                                         trigger: nil))
    }

    // Show the banner even while ClaudeBro is frontmost-but-not-focused.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            self.onActivate?()
            completionHandler()
        }
    }
}
