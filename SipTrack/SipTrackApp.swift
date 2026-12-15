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
    @StateObject private var store: StoreManager
    @StateObject private var appState: AppState
    @StateObject private var friends: FriendsStore
    @StateObject private var activity: ActivityStore
    @StateObject private var adManager = AdManager.shared
    @StateObject private var firebase  = FirebaseManager.shared
    @StateObject private var countryDetector = LocationCountryDetector()

    /// The autoclosures run when SwiftUI first builds the state objects, which
    /// configures Firebase and builds `AppServices` (see `FirebaseSetup`).
    init() {
        // Friends' photo posts load through FeedPhotoLoader, which keeps the files in the
        // shared URLCache. Its default size holds only a handful of them, so scrolling back
        // up the feed downloaded each photo again. Set before anything loads a URL.
        URLCache.shared = URLCache(memoryCapacity: 50 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024)
        _store    = StateObject(wrappedValue: AppServices.shared.store)
        _appState = StateObject(wrappedValue: AppServices.shared.appState)
        _friends  = StateObject(wrappedValue: AppServices.shared.friends)
        _activity = StateObject(wrappedValue: AppServices.shared.activity)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .environmentObject(friends)
                .environmentObject(activity)
                .environmentObject(store)
                .environmentObject(adManager)
                .environmentObject(firebase)
                .environmentObject(countryDetector)
                .preferredColorScheme(.dark)
                .task {
                    PostTrace.log("launch", "build=\(AppVersion.current)")
                    PostTrace.removeLeftovers()
                    firebase.startListening()
                    // Photos still queued from the last run.
                    PhotoPostCenter.shared.resume()
                    Task {
                        await store.refreshStatus()
                        appState.syncSubscriptionFromStore()
                    }
                    Task {
                        await ConsentManager.shared.gatherConsentAndInitializeAds()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    PostTrace.log("active")
                    // What the post trace holds that the server hasn't had yet.
                    firebase.sendPostTrace()
                    Haptics.shared.prepare()
                    appState.refreshWaterReminder()
                    appState.refreshLiveState()
                    appState.refreshOnForeground()
                    // Back in front with a night running, a photo is likely next: wake the
                    // posting function now, as the camera does, so the post doesn't wait on
                    // a cold start (at most once a minute, see `PostWarmUp`).
                    if let night = appState.activeEvent {
                        NightPhotoCapture.warmUp(night, appState: appState)
                    }
                    // Back in front: posts waiting out a back-off go now.
                    PhotoPostCenter.shared.makeDueNow()
                    Task {
                        await store.refreshStatus()
                        appState.syncSubscriptionFromStore()
                        await ConsentManager.shared.refreshOnForeground()
                        if firebase.isSignedIn {
                            AdManager.shared.showAppOpenAdIfReady(isPro: appState.isPro)
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                    PostTrace.log("terminate")
                }
                // Killed for memory leaves no "background" line, like a crash; this tells them apart.
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    PostTrace.log("memory")
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                    PostTrace.log("background")
                    Haptics.shared.stop()
                    appState.refreshLiveState()
                    LiveActivityRefresh.schedule(active: appState.activeEvent != nil)
                }
                .onChange(of: store.isPro) { _, _ in
                    appState.syncSubscriptionFromStore()
                }
                // A post the server has just confirmed, from wherever it was taken.
                .onReceive(PhotoPostCenter.shared.didPost) { notice in
                    NightPhotoCapture.posted(notice, appState: appState)
                }
                .onOpenURL { url in
                    // Phone auth's reCAPTCHA fallback returns through a URL.
                    if firebase.handlesAuthURL(url) { return }
                    if GIDSignIn.sharedInstance.handle(url) { return }
                    if let username = FriendLink.username(from: url) {
                        // The app-open ad would present on the same root as the sheet.
                        AdManager.shared.suppressAppOpenAd(for: 30)
                        appState.pendingFriendLink = username
                        return
                    }
                    guard url.scheme == "siptrack",
                          let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                          let eventId = components.queryItems?.first(where: { $0.name == "event" })?.value
                    else { return }

                    // Logging links only count for the night that is running: any app
                    // can open a siptrack:// URL, and an old or guessed id must not log.
                    let mayLog = LogDeepLink.accepts(eventId: eventId, activeEventId: appState.activeEvent?.id)
                    switch url.host {
                    case "drink":
                        if mayLog, let typeId = components.queryItems?.first(where: { $0.name == "type" })?.value {
                            appState.addDrink(eventId: eventId, drinkTypeId: typeId)
                        }
                    case "water":
                        if mayLog { appState.addWater(eventId: eventId) }
                    case "camera":
                        // RootView checks the night is still running. The app-open
                        // ad would present on the same root and knock the camera out.
                        AdManager.shared.suppressAppOpenAd(for: 30)
                        appState.cameraRequest = CameraRequest(eventId: eventId)
                    default:
                        break
                    }
                }
        }
        // iOS suspends the app when the phone locks, so the 10 s tick stops and the
        // lock-screen BAC freezes. Background app refresh is the only way to run
        // without a push server; iOS decides when (often every 15-30 min, less on
        // low battery), so this narrows the gap rather than closing it.
        .backgroundTask(.appRefresh(LiveActivityRefresh.identifier)) {
            await MainActor.run {
                appState.refreshLiveState()
                // Before the first unlock after a restart the night isn't read yet:
                // keep the refreshes coming rather than take that for "no night".
                LiveActivityRefresh.schedule(active: appState.activeEvent != nil || !appState.localDataReady)
            }
        }
    }
}

/// `siptrack://drink` and `siptrack://water` (widgets, Live Activity) log only into
/// the active night.
enum LogDeepLink {
    nonisolated static func accepts(eventId: String, activeEventId: String?) -> Bool {
        !eventId.isEmpty && eventId == activeEventId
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
        AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
        #else
        AppCheck.setAppCheckProviderFactory(ProductionAppCheckProviderFactory())
        #endif
        FirebaseApp.configure()
    }
}

/// The app's long-lived stores. Built by the app delegate right after Firebase is
/// configured (they read `FirebaseManager.shared`), and read by `SipTrackApp`.
final class AppServices {
    static let shared = AppServices()

    let store: StoreManager
    let appState: AppState
    let friends: FriendsStore
    let activity: ActivityStore

    private init() {
        // Normally a no-op: didFinishLaunching configured Firebase already. Kept so
        // nothing can reach the stores before Firebase exists.
        FirebaseSetup.configureIfNeeded()
        let s = StoreManager()
        let state = AppState(store: s)
        let friendsStore = FriendsStore(appState: state)
        store = s
        appState = state
        friends = friendsStore
        activity = ActivityStore(friends: friendsStore)
        WatchBridge.shared.appState = state
        PushRegistration.onOpen = { [weak state] route in
            guard let state else { return }
            switch route {
            case .friends:
                state.pendingOpenFriends = true
            case .friendRequest(let username):
                // RootView switches to Social (after a cold-launch sign-in restore), which
                // opens the bell's list on the request.
                AdManager.shared.suppressAppOpenAd(for: 30)
                state.pendingActivity = .requests(username: username)
            case .friendAccepted(let username, let itemId):
                // The same way to Social, which opens the new friend's profile.
                AdManager.shared.suppressAppOpenAd(for: 30)
                state.pendingActivity = .profile(username: username, itemId: itemId)
            case .add(let username):
                // The same add sheet a shared profile link opens.
                AdManager.shared.suppressAppOpenAd(for: 30)
                state.pendingFriendLink = username
            case .social:
                state.selectedTab = .social
            case .appStore:
                state.pendingAppStore = true
            case .thread(let owner, let startedAt, let photoId, let commentId, let itemId):
                // The same way to Social, which opens the photo with the comment marked. A
                // push names nobody: the photo's screen takes the owner's name from the night.
                AdManager.shared.suppressAppOpenAd(for: 30)
                state.pendingActivity = .photo(ActivityPhotoTarget(
                    key: NightKey(owner: owner, startedAt: startedAt, photoId: photoId),
                    ownerName: "",
                    commentId: commentId,
                    itemId: itemId
                ))
            }
        }
        // Lock-screen buttons. iOS runs these in a background launch and ends it
        // when the intent returns, so each one waits for the lock screen and the
        // push server to hear about the change first.
        LiveActivityActions.openCamera = { [weak state] eventId in
            // The app-open ad would present on the same root and knock the camera out.
            AdManager.shared.suppressAppOpenAd(for: 30)
            state?.cameraRequest = CameraRequest(eventId: eventId)
        }
        // Not before the phone's first unlock after a restart: the night isn't read
        // yet, and the log would land in an empty list and be lost.
        LiveActivityActions.addDrink = { [weak state] eventId, drinkTypeId in
            guard let state, state.localDataReady else { return }
            let name = state.allDrinkTypes.first { $0.id == drinkTypeId }?.name ?? "Drink"
            LiveActivityManager.shared.alertOnNextUpdate("\(name) added")
            state.addDrink(eventId: eventId, drinkTypeId: drinkTypeId)
            await LiveActivityManager.shared.flush()
            await LiveActivityActions.showActionBriefly()
        }
        LiveActivityActions.addWater = { [weak state] eventId in
            guard let state, state.localDataReady else { return }
            LiveActivityManager.shared.alertOnNextUpdate("Water added")
            state.addWater(eventId: eventId)
            await LiveActivityManager.shared.flush()
            await LiveActivityActions.showActionBriefly()
        }
    }
}
