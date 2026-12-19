import UIKit
import UserNotifications

/// Remote push for friend requests and contacts joining. The permission prompt only
/// appears once there is a reason for it (the user sent a request or received one),
/// never at launch.
enum PushRegistration {
    /// Called when a remote push is tapped. Set by `AppContainer`.
    static var onOpen: ((PushRoute) -> Void)?

    /// Ask only while undecided, and only once a request exists in either direction.
    nonisolated static func shouldAsk(sentCount: Int, incomingCount: Int, status: UNAuthorizationStatus) -> Bool {
        status == .notDetermined && (sentCount > 0 || incomingCount > 0)
    }

    nonisolated static func isAuthorized(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional || status == .ephemeral
    }

    /// APNs wants lowercase hex; the server validates `/^[0-9a-f]{32,400}$/`.
    nonisolated static func hexString(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }

    /// Prompts (if `shouldAsk`) and registers on grant. Safe to call repeatedly.
    static func requestIfNeeded(sentCount: Int = 0, incomingCount: Int = 0) async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        if shouldAsk(sentCount: sentCount, incomingCount: incomingCount, status: status) {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            if granted { UIApplication.shared.registerForRemoteNotifications() }
        } else if isAuthorized(status) {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    /// Sign-in: never prompts, only refreshes the token when already allowed.
    /// Launch needs no call: it registers unconditionally (see `AppDelegate`).
    static func registerIfAuthorized() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if isAuthorized(status) { UIApplication.shared.registerForRemoteNotifications() }
    }
}
