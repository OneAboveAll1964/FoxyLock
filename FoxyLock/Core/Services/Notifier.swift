import Foundation
import UserNotifications

/// Posts FoxyLock's notifications (failed unlock attempts).
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    private var center: UNUserNotificationCenter { .current() }

    func start() {
        center.delegate = self
    }

    /// Asks for permission to show notifications. Returns whether they are allowed.
    @discardableResult
    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func failedAttempt(appName: String) {
        let time = Date().formatted(date: .omitted, time: .shortened)
        post(title: "Failed attempt to unlock \(appName)",
             body: "A wrong password or fingerprint was used at \(time).")
    }

    private func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.interruptionLevel = .timeSensitive
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task {
            if await authorizationStatus() == .notDetermined {
                await requestAuthorization()
            }
            try? await center.add(request)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
