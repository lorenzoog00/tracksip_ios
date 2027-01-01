import BackgroundTasks
import SwiftUI

@main
struct SipTrackApp: App {

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var friends: FriendsStore
    @StateObject private var activity: ActivityStore
    @StateObject private var firebase  = FirebaseManager.shared
    @StateObject private var countryDetector = LocationCountryDetector()
    /// Owned by `AppContainer`, like the stores above. Read, never stored: `init` runs
    /// before there is an application, and building the container there would build the
    /// stores too early (see `FirebaseSetup`).
    private var app: AppLifecycle { AppContainer.shared.app }
    private var router: Router { AppContainer.shared.router }
    private var findFriends: FindFriendsStore { AppContainer.shared.findFriends }
    private var invites: InviteEnvironment { AppContainer.shared.invites }
    private var settings: SettingsEnvironment { AppContainer.shared.settings }
    private var profileReads: FriendProfileReads { AppContainer.shared.profileReads }
    private var nightActions: NightActions { AppContainer.shared.nightActions }
    private var nightStories: NightStoryStore { AppContainer.shared.nightStories }
    private var nightCamera: NightCameraStore { AppContainer.shared.nightCamera }
    private var monitoring: any Monitoring { AppContainer.shared.monitoring }
    private var container: AppContainer { AppContainer.shared }

    /// The autoclosures run when SwiftUI first builds the state objects, which
    /// configures Firebase and builds `AppContainer` (see `FirebaseSetup`).
    init() {
        // Friends' photo posts load through FeedPhotoLoader, which keeps the files in the
        // shared URLCache. Its default size holds only a handful of them, so scrolling back
        // up the feed downloaded each photo again. Set before anything loads a URL.
        URLCache.shared = URLCache(memoryCapacity: 50 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024)
        _friends  = StateObject(wrappedValue: AppContainer.shared.friends)
        _activity = StateObject(wrappedValue: AppContainer.shared.activity)
    }

    var body: some Scene {
        WindowGroup {
            RootView(effects: container.rootEffects)
                .appStores(app)
                .environmentObject(container.tabBarCovers)
                .environmentObject(container.tabBarVisibility)
                .environmentObject(container.keyboard)
                .environmentObject(container.launchFeed)
                .environmentObject(NoticeCenter.shared)
                .environment(\.appTabBarClaimer, container.tabBarVisibility.claimer)
                .environmentObject(friends)
                .environmentObject(activity)
                .environmentObject(firebase)
                .environmentObject(countryDetector)
                .environment(router)
                .environment(findFriends)
                .environment(invites)
                .environment(settings)
                .environment(profileReads)
                .environment(nightActions)
                .environment(nightStories)
                .environment(nightCamera)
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
                    app.liveNight.refreshWaterReminder()
                    app.liveNight.refreshLiveState()
                    app.reports.scheduleMemories()
                    // In front before the unlock notification reached the app: read the files
                    // now. That load runs the full launch pull itself.
                    if app.localDataReady { app.cloudSync.refreshOnForeground() } else { app.loadAfterUnlock() }
                    // Back in front with a night running, a photo is likely next: wake the
                    // posting function now, as the camera does, so the post doesn't wait on
                    // a cold start (at most once a minute, see `PostWarmUp`).
                    if let night = app.nightStore.activeEvent {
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
                    app.liveNight.refreshLiveState()
                    LiveActivityRefresh.schedule(active: app.nightStore.activeEvent != nil)
                }
                // A post the server has just confirmed, from wherever it was taken.
                .onReceive(PhotoPostCenter.shared.didPost) { notice in
                    nightCamera.posted(notice)
                }
                .onOpenURL { url in
                    // Phone auth's reCAPTCHA fallback and Google's sign-in return through a URL.
                    if firebase.handlesAuthURL(url) { return }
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
                app.liveNight.refreshLiveState()
                // Before the first unlock after a restart the night isn't read yet:
                // keep the refreshes coming rather than take that for "no night".
                LiveActivityRefresh.schedule(active: app.nightStore.activeEvent != nil || !app.localDataReady)
            }
        }
    }
}

extension LiveActivityActions {
    /// Ends a lock-screen tap as soon as the card shows it. Behind it, with the app held
    /// awake, "Red Wine added" goes after a few seconds and the push server hears of the
    /// change. The message never waits for the server: with a bad signal iOS suspended the
    /// app first, and the message stayed on the card.
    static func finishTap() async {
        let hold = BackgroundHold("Finishing a lock-screen tap")
        await LiveActivityManager.shared.waitForCard()
        Task {
            try? await Task.sleep(for: .seconds(5))
            await LiveActivityManager.shared.clearAction()
            await LiveActivityManager.shared.finishSync()
            hold.end()
        }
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
