import Foundation
import UserNotifications
import AppKit
import os

enum NotificationAuthorization: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
}

/// Delivers battery alerts to the user.
@MainActor
protocol AlertNotifying: AnyObject {
    func currentAuthorization() async -> NotificationAuthorization
    /// Prompts only when the user has not decided yet.
    func requestAuthorizationIfNeeded() async -> NotificationAuthorization
    func post(_ alert: BatteryAlert, isTest: Bool)
    /// Clears delivered battery alerts (called once the battery has recovered).
    func removeDeliveredAlerts()
}

/// Native macOS notifications via the UserNotifications framework.
///
/// Notifications are posted silently; the sound is played by `SoundService`, so
/// the user still hears the alert if banners are denied or set to "None".
@MainActor
final class NotificationService: NSObject, AlertNotifying, UNUserNotificationCenterDelegate {
    private static let testIdentifier = "com.macbatteryguardian.alert.test"

    private var center: UNUserNotificationCenter { .current() }

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func currentAuthorization() async -> NotificationAuthorization {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return .authorized
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .denied
        }
    }

    func requestAuthorizationIfNeeded() async -> NotificationAuthorization {
        let current = await currentAuthorization()
        guard current == .notDetermined else { return current }
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            Log.notifications.notice("Notification permission \(granted ? "granted" : "denied", privacy: .public)")
            return granted ? .authorized : .denied
        } catch {
            Log.notifications.error("Notification permission request failed: \(error.localizedDescription, privacy: .public)")
            return .denied
        }
    }

    func post(_ alert: BatteryAlert, isTest: Bool) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.message
        if isTest { content.subtitle = "Test notification" }
        content.sound = nil // played by SoundService to avoid a double sound

        // A fixed identifier per alert kind replaces rather than stacks notifications.
        let request = UNNotificationRequest(
            identifier: isTest ? Self.testIdentifier : alert.notificationIdentifier,
            content: content,
            trigger: nil
        )
        center.add(request) { error in
            if let error {
                Log.notifications.error("Could not deliver notification: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func removeDeliveredAlerts() {
        center.removeDeliveredNotifications(withIdentifiers: [
            BatteryAlert.low(percentage: 0).notificationIdentifier,
            BatteryAlert.critical(percentage: 0).notificationIdentifier,
        ])
    }

    /// Opens this app's page in System Settings › Notifications.
    static func openSystemNotificationSettings() {
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        let candidates = [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)",
            "x-apple.systempreferences:com.apple.preference.notifications",
        ]
        for string in candidates {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Show banners even while the menu bar popover is open (app is "active").
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }
}
