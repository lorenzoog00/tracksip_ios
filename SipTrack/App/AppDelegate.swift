import UIKit
import UserNotifications

/// Which ways the app may turn. Every screen is laid out for portrait (the night camera
/// held sideways drew its preview on its side), so iPhone stays portrait, except while the
/// full-screen BAC chart is up: it widens `allowed` and asks for landscape itself. iPad
/// keeps every orientation, which Split View needs.
enum AppOrientation {
    static var allowed: UIInterfaceOrientationMask = .portrait

    nonisolated static func mask(isPad: Bool, allowed: UIInterfaceOrientationMask) -> UIInterfaceOrientationMask {
        isPad ? .all : allowed
    }

    /// Changes `allowed` and has the scene ask again.
    static func allow(_ mask: UIInterfaceOrientationMask, in scene: UIWindowScene?) {
        allowed = mask
        scene?.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppOrientation.mask(isPad: UIDevice.current.userInterfaceIdiom == .pad, allowed: AppOrientation.allowed)
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Usually already done by SwiftUI building the state objects; kept so push
        // taps and lock-screen intents always find Firebase and the stores.
        FirebaseSetup.configureIfNeeded()
        _ = AppContainer.shared
        // The notification delegate must be in place before launch finishes or a
        // cold-start tap on a push is never delivered.
        _ = WaterReminderManager.shared
        #if DEBUG
        if DemoWorld.isOn { return true } // The demo registers for no push and starts no ad network.
        #endif
        // Firebase phone auth's silent check needs an APNs token. iOS hands one
        // over without asking the user and shows nothing; our server only gets
        // it once notifications are allowed (see below).
        application.registerForRemoteNotifications()
        AdAttribution.start(application, launchOptions: launchOptions)
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        // Never straight to Auth: if its phone-auth setup didn't run, this traps
        // (TestFlight 1.0.9's launch crash). FirebaseManager waits until it's ready.
        FirebaseManager.shared.setAPNSToken(deviceToken)
        let token = PushRegistration.hexString(deviceToken)
        // Launch now registers without permission, for phone auth. Uploading only
        // when allowed keeps things as they were: registering used to happen
        // only after permission. Checked in the task so this callback never blocks.
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            guard PushRegistration.isAuthorized(status) else { return }
            await FirebaseManager.shared.registerPushToken(token)
        }
    }

    /// Firebase phone auth's silent push is the only one handled here. Friend
    /// and thread pushes are visible ones, opened through `WaterReminderManager`.
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        _ = FirebaseManager.shared.handlesAuthNotification(userInfo)
        completionHandler(.noData)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NSLog("Remote notification registration failed: %@", error.localizedDescription)
    }
}
