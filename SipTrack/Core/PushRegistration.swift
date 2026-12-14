import UIKit
import UserNotifications
import FirebaseAuth

/// Where a tapped remote push leads. The server sends `route` (and `username`)
/// beside `aps`; pushes from before that field existed are friend requests.
nonisolated enum PushRoute: Equatable, Sendable {
    /// My friends: a request arrived or was accepted.
    case friends
    /// The add sheet for someone who has you in their contacts.
    case add(username: String)
    /// Social, where someone without a profile picks a username.
    case social
    /// The App Store page: an update announcement (`scripts/announce-update.mjs`).
    case appStore
    /// The comment sheet of one photo: a reaction, comment, reply or mention on it.
    case thread(owner: String, startedAt: Int64, photoId: String)

    init(userInfo: [AnyHashable: Any]) {
        switch userInfo["route"] as? String {
        case "add":
            if let name = (userInfo["username"] as? String)?.lowercased(), FriendLink.isValid(name) {
                self = .add(username: name)
            } else {
                self = .social
            }
        case "social":
            self = .social
        case "update":
            self = .appStore
        case "thread":
            // The owner is a path segment of the thread doc id, so no slash. A photo id is
            // letters and digits only (no "/" or "_"). Older versions of the app still react
            // to and comment on a night itself, which has no sheet: that push has no photo
            // id, and opens Social.
            if let owner = userInfo["owner"] as? String, !owner.isEmpty, !owner.contains("/"),
               let startedAt = Self.millis(userInfo["started_at"]),
               let photoId = userInfo["photo_id"] as? String, Self.isValidPhotoId(photoId) {
                self = .thread(owner: owner, startedAt: startedAt, photoId: photoId)
            } else {
                self = .social
            }
        default:
            self = .friends
        }
    }

    private static func isValidPhotoId(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// Epoch milliseconds as APNs hands them over: an NSNumber from the JSON, or a
    /// Swift Int, Int64 or Double. Nil for anything else, fractions, or not positive.
    private static func millis(_ value: Any?) -> Int64? {
        let ms: Int64?
        switch value {
        case let v as Int64: ms = v
        case let v as Int: ms = Int64(v)
        case let v as Double: ms = v.isFinite ? Int64(exactly: v) : nil
        case let v as NSNumber: ms = Int64(exactly: v.doubleValue)
        default: ms = nil
        }
        guard let ms, ms > 0 else { return nil }
        return ms
    }
}

/// `notification_prefs/{uid}`: which social pushes the server sends. A missing doc or
/// key, or anything that isn't a bool, means on.
nonisolated struct NotificationPrefs: Equatable, Sendable {
    var reactions = true
    var comments = true
    /// Replies on a night, and mentions.
    var replies = true
    /// A friend starting a night (`friend_nights`).
    var friendNights = true
    /// Update announcements (`app_news`). Off until the user turns it on: Apple only
    /// allows promotional pushes to people who asked for them.
    var appNews = false

    static let allOn = NotificationPrefs()

    init() {}

    init(data: [String: Any]) {
        reactions = data["reactions"] as? Bool ?? true
        comments = data["comments"] as? Bool ?? true
        replies = data["replies"] as? Bool ?? true
        friendNights = data["friend_nights"] as? Bool ?? true
        appNews = data["app_news"] as? Bool ?? false
    }
}

/// The one-time notice about what is new, which also asks about App news. Change `id`
/// and the words with each update worth announcing.
nonisolated enum WhatsNew {
    static let id = "2026-12"
    static let title = "Bye bye ads 👋"
    static let message = "Photos, comments and reactions with your friends are here, all free with no ads."
        + "\n\nWant a notification when there's something new? You can turn it off in Settings."

    private static let seenKey = "siptrack.whats-new.seen"

    static var isUnseen: Bool { UserDefaults.standard.string(forKey: seenKey) != id }

    static func markSeen() { UserDefaults.standard.set(id, forKey: seenKey) }
}

/// Coach is on by default for new accounts: they choose it on the disclaimer step. The
/// accounts from before have it off (the cloud stored "never chose" as off), so each is
/// asked once on each phone. Their data goes to Anthropic only after that tap (App Store
/// guideline 5.1.2(i)), never because of a default.
nonisolated enum CoachIntro {
    static let title = "Coach is ready"
    static let message = "Coach writes a report after each night, a weekly recap and a plan for the morning after."
        + "\n\nTo write them, your drink logs, BAC estimates, body measurements, night details and how you feel"
        + " the morning after are sent to Anthropic. AI can be wrong and is not medical advice."
        + " You can turn it off any time in Settings."

    private static func key(_ uid: String) -> String { "siptrack.coach-intro.answered.\(uid)" }

    static func isAnswered(uid: String) -> Bool { UserDefaults.standard.bool(forKey: key(uid)) }

    static func markAnswered(uid: String) { UserDefaults.standard.set(true, forKey: key(uid)) }

    static func forget(uid: String) { UserDefaults.standard.removeObject(forKey: key(uid)) }

    /// Whether to ask now. Waits for the cloud profile, which may already have Coach on
    /// from another phone.
    static func shouldAsk(coachOn: Bool, onboardingComplete: Bool, cloudMerged: Bool, answered: Bool) -> Bool {
        !coachOn && !answered && onboardingComplete && cloudMerged
    }
}

/// Remote push for friend requests and contacts joining. The permission prompt only
/// appears once there is a reason for it (the user sent a request or received one),
/// never at launch.
enum PushRegistration {
    /// Called when a remote push is tapped. Set by `SipTrackApp`.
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
        _ = AppServices.shared
        // The notification delegate must be in place before launch finishes or a
        // cold-start tap on a push is never delivered.
        _ = WaterReminderManager.shared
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
