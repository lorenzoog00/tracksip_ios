import Foundation
import SwiftUI
import FirebaseCore
import FirebaseAppCheck
import FirebaseAuth
import GoogleSignIn
import BackgroundTasks
import Combine

@main
struct SipTrackApp: App {

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState: AppState
    @StateObject private var friends: FriendsStore
    @StateObject private var activity: ActivityStore
    @StateObject private var firebase  = FirebaseManager.shared
    @StateObject private var countryDetector = LocationCountryDetector()
    /// Owned by `AppContainer`, like the stores above. Read, never stored: `init` runs
    /// before there is an application, and building the container there would build the
    /// stores too early (see `FirebaseSetup`).
    private var router: Router { AppContainer.shared.router }
    private var reports: ReportsStore { AppContainer.shared.reports }
    private var findFriends: FindFriendsStore { AppContainer.shared.findFriends }
    private var invites: InviteEnvironment { AppContainer.shared.invites }
    private var settings: SettingsEnvironment { AppContainer.shared.settings }
    private var profileReads: FriendProfileReads { AppContainer.shared.profileReads }
    private var nightActions: NightActions { AppContainer.shared.nightActions }
    private var nightStories: NightStoryStore { AppContainer.shared.nightStories }
    private var nightCamera: NightCameraStore { AppContainer.shared.nightCamera }
    private var monitoring: any Monitoring { AppContainer.shared.monitoring }
    private var session: SessionStore { AppContainer.shared.session }
    private var profile: ProfileStore { AppContainer.shared.profile }

    /// The autoclosures run when SwiftUI first builds the state objects, which
    /// configures Firebase and builds `AppContainer` (see `FirebaseSetup`).
    init() {
        // Friends' photo posts load through FeedPhotoLoader, which keeps the files in the
        // shared URLCache. Its default size holds only a handful of them, so scrolling back
        // up the feed downloaded each photo again. Set before anything loads a URL.
        URLCache.shared = URLCache(memoryCapacity: 50 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024)
        _appState = StateObject(wrappedValue: AppContainer.shared.appState)
        _friends  = StateObject(wrappedValue: AppContainer.shared.friends)
        _activity = StateObject(wrappedValue: AppContainer.shared.activity)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .environment(appState.coach)
                .environment(appState.challengesStore)
                .environment(appState.drinkCatalog)
                .environment(appState.nightStore)
                .environment(appState.liveNight)
                .environmentObject(friends)
                .environmentObject(activity)
                .environmentObject(firebase)
                .environmentObject(countryDetector)
                .environment(router)
                .environment(reports)
                .environment(findFriends)
                .environment(invites)
                .environment(settings)
                .environment(profileReads)
                .environment(nightActions)
                .environment(nightStories)
                .environment(nightCamera)
                .environment(session)
                .environment(profile)
                .preferredColorScheme(.dark)
                .task {
                    monitoring.step("launch", "build=\(AppVersion.current)")
                    firebase.startListening()
                    // Photos still queued from the last run.
                    PhotoPostCenter.shared.resume()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    monitoring.step("active")
                    Haptics.shared.prepare()
                    appState.liveNight.refreshWaterReminder()
                    appState.liveNight.refreshLiveState()
                    appState.refreshOnForeground()
                    // Back in front with a night running, a photo is likely next: wake the
                    // posting function now, as the camera does, so the post doesn't wait on
                    // a cold start (at most once a minute, see `PostWarmUp`).
                    if let night = appState.activeEvent {
                        nightCamera.warmUp(night)
                    }
                    // Back in front: posts waiting out a back-off go now.
                    PhotoPostCenter.shared.makeDueNow()
                    Task {
                        await TrackingPermission.shared.refreshOnForeground()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                    monitoring.step("terminate")
                }
                // Killed for memory leaves no "background" line, like a crash; this tells them apart.
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    monitoring.step("memory")
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                    monitoring.step("background")
                    Haptics.shared.stop()
                    appState.liveNight.refreshLiveState()
                    LiveActivityRefresh.schedule(active: appState.activeEvent != nil)
                }
                // A post the server has just confirmed, from wherever it was taken.
                .onReceive(PhotoPostCenter.shared.didPost) { notice in
                    nightCamera.posted(notice)
                }
                .onOpenURL { url in
                    // Phone auth's reCAPTCHA fallback returns through a URL.
                    if firebase.handlesAuthURL(url) { return }
                    if GIDSignIn.sharedInstance.handle(url) { return }
                    // A friend link, or a widget's or the Live Activity's link.
                    if let link = DeepLink(url: url) { router.open(link) }
                }
        }
        // iOS suspends the app when the phone locks, so the 10 s tick stops and the
        // lock-screen BAC freezes. Background app refresh is the only way to run
        // without a push server; iOS decides when (often every 15-30 min, less on
        // low battery), so this narrows the gap rather than closing it.
        .backgroundTask(.appRefresh(LiveActivityRefresh.identifier)) {
            await MainActor.run {
                appState.liveNight.refreshLiveState()
                // Before the first unlock after a restart the night isn't read yet:
                // keep the refreshes coming rather than take that for "no night".
                LiveActivityRefresh.schedule(active: appState.activeEvent != nil || !appState.localDataReady)
            }
        }
    }
}

extension LiveActivityActions {
    /// Leaves "Red Wine added" on the card for a few seconds, then clears it.
    /// iOS keeps the background launch alive while an intent runs, so waiting
    /// here is what lets the message go away without the app being opened.
    static func showActionBriefly() async {
        try? await Task.sleep(for: .seconds(5))
        await LiveActivityManager.shared.clearAction()
    }
}

enum LiveActivityRefresh {
    static let identifier = "com.lorenzoog.siptrack.liveactivity.refresh"

    static func schedule(active: Bool) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        guard active else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 5 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

private final class ProductionAppCheckProviderFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        AppAttestProvider(app: app)
    }
}

/// Configures Firebase once, from whichever comes first: SwiftUI building the
/// app's state objects (which, on iOS 26, happens before `didFinishLaunching`)
/// or the app delegate. That is too early for Firebase Auth's phone-auth
/// managers, so phone verification runs on a second Firebase app configured
/// later (see `FirebaseManager.preparePhoneAuth`); everything else is fine.
enum FirebaseSetup {
    /// A flag, not `FirebaseApp.app() == nil`: asking Firebase before it is
    /// configured logs an error on every cold launch.
    private static var configured = false

    static func configureIfNeeded() {
        guard !configured else { return }
        configured = true
        #if DEBUG
        #if targetEnvironment(simulator)
        // The debug token registered in the Firebase console, kept on the Mac outside the
        // repository (docs/WORKFLOW.md), so every simulator and every ⌘R passes App Check.
        if let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"],
           let token = try? String(contentsOfFile: home + "/.tracksip/appcheck-debug-token", encoding: .utf8) {
            UserDefaults.standard.set(token.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "GACAppCheckDebugToken")
        }
        #endif
        AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
        #else
        AppCheck.setAppCheckProviderFactory(ProductionAppCheckProviderFactory())
        #endif
        FirebaseApp.configure()
    }
}
