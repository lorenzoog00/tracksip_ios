import Foundation
import MessageUI
import Observation
import UIKit

/// The composition root: the one place that builds the app's long-lived stores and connects
/// them to each other, and the only one that may reach a legacy singleton to do it. Built by
/// the app delegate right after Firebase is configured (the stores read
/// `FirebaseManager.shared`), and read by `SipTrackApp`.
final class AppContainer {
    static let shared = AppContainer()

    /// The stores of this phone's data, and the launch, unlock and sign-out that load and clear them.
    let app: AppLifecycle
    let friends: FriendsStore
    let activity: ActivityStore
    let router: Router
    /// Crashlytics, Analytics (off until `MonitoringSwitch.analytics`) and the phone's log.
    /// Another backend is one more `Monitoring` type, built on this line instead.
    let monitoring: any Monitoring

    // The services: every call to the network or the system that a new feature makes goes
    // through one of these, so its store can be built on fakes in a test.
    let social: any SocialService
    let contacts: any ContactsService
    let auth: any AuthService
    let friendsLocal: any FriendsLocalStore

    /// Search, suggestions, the contacts check and invites, behind the Friends screens.
    let findFriends: FindFriendsStore
    /// The other apps an invite goes out through.
    let invites: InviteEnvironment
    /// Notifications, notices and the clipboard, for Settings.
    let settings: SettingsEnvironment
    /// Someone's card and stats, for their profile.
    let profileReads: FriendProfileReads
    /// Starting, editing and deleting a night, with everything else each one reaches.
    let nightActions: NightActions
    /// What every night camera reads and does: the stamp, whether a shot posts, and posting it.
    let nightCamera: NightCameraStore
    /// Each night's story: captions, photos left out, its video.
    let nightStories = NightStoryStore(storage: DataStore.shared, photos: { NightPhotoStore.assets(eventId: $0) },
                                       deletePhoto: { await PhotoPostCenter.shared.delete(localAssetId: $0) })

    // The app's shell: what the tab bar, the launch logo and the root read and report.
    /// The centre's sheet and camera, up or on their way down.
    let tabBarCovers = AppTabBarCovers()
    /// The screens hiding the bar.
    let tabBarVisibility = AppTabBarVisibility()
    let keyboard = KeyboardPresence()
    /// Social's first answer, and whether the launch logo still covers the app.
    let launchFeed = LaunchFeedState()
    /// What the root sets off beyond its stores.
    let rootEffects = RootEffects(
        noticeShowing: { NoticeCenter.shared.current != nil },
        dismissToasts: { ToastCenter.shared.dismissAll() },
        wallToasts: { ToastCenter.shared.setWalled($0) },
        allowTrackingPrompt: { await TrackingPermission.shared.setPromptsAllowed($0) },
        turnOnAppNews: {
            if await WaterReminderManager.shared.requestPermissionIfNeeded() {
                await PushRegistration.registerIfAuthorized()
            }
            try? await FirebaseManager.shared.setNotificationPref("app_news", on: true)
        },
        appIsActive: { UIApplication.shared.applicationState == .active },
        endEditing: {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    )

    private init() {
        // Normally a no-op: didFinishLaunching configured Firebase already. Kept so
        // nothing can reach the stores before Firebase exists.
        FirebaseSetup.configureIfNeeded()
        let monitoring: any Monitoring = FirebaseMonitoring(analytics: MonitoringSwitch.analytics)
        self.monitoring = monitoring
        monitoring.set(.appVersion(AppVersion.current))
        // Before anything calls the backend: every call reports its failures through it.
        FirebaseManager.shared.monitoring = monitoring
        // Before the stores load: a file that does not read whole is copied aside and reported.
        DataStore.shared.reportUnreadable = { unreadable in
            monitoring.step("storage.unreadable",
                            "file=\(unreadable.key) dropped=\(unreadable.droppedRecords.map(String.init) ?? "all")")
            monitoring.error(unreadable, where: "storage.load")
        }
        FirebaseMonitoring.removeOldPostTrace()
        let services = AppServices.live()
        let auth = services.auth
        let state = AppLifecycle(services: services)
        state.nightOps.monitoring = monitoring
        let friendsStore = FriendsStore(links: state.friendsLinks, service: FirebaseFriendsService(),
                                        social: FirebaseSocialService())
        app = state
        friends = friendsStore
        activity = ActivityStore(friends: friendsStore, service: FirebaseActivityService())
        let social = FirebaseSocialService()
        let contacts = SystemContactsService()
        let friendsLocal = DefaultsFriendsLocalStore()
        self.social = social
        self.contacts = contacts
        self.auth = auth
        self.friendsLocal = friendsLocal
        // Reactions and comments: every `ThreadStore` made from here on goes through it.
        ThreadStore.service = FirebaseThreadService()
        findFriends = FindFriendsStore(social: social, contacts: contacts, auth: auth, local: friendsLocal,
                                       uid: { friendsStore.currentUid })
        invites = InviteEnvironment(
            canOpenWhatsApp: {
                guard let probe = URL(string: "whatsapp://") else { return false }
                return UIApplication.shared.canOpenURL(probe)
            },
            canSendText: { MFMessageComposeViewController.canSendText() },
            open: { await UIApplication.shared.open($0) },
            copy: { UIPasteboard.general.string = $0 }
        )
        settings = SettingsEnvironment(
            requestNotifications: {
                let granted = await WaterReminderManager.shared.requestPermissionIfNeeded()
                if granted { await PushRegistration.registerIfAuthorized() }
                return granted
            },
            showNotice: { NoticeCenter.shared.show($0) },
            copy: { text in
                UIPasteboard.general.string = text
                ToastCenter.shared.show(Toast(icon: "doc.on.doc", tone: .success, message: "Copied"), for: 2)
            }
        )
        profileReads = FriendProfileReads(
            publicProfile: { uid in try await FirebaseManager.shared.fetchPublicProfile(uid: uid) },
            stats: { uid in try await FirebaseManager.shared.fetchProfileStats(uid: uid) }
        )
        let nightActions = NightActions(
            start: { state.nightOps.createEvent(name: $0.name, drivingMode: $0.drivingMode, bacLimit: $0.bacLimit,
                                                targetBAC: $0.targetBAC, stomachState: $0.stomachState,
                                                incognito: $0.incognito) },
            delete: { state.nightOps.deleteEvent($0) },
            saveNotes: { state.nightOps.updateEventNotes(id: $0, notes: $1) },
            retrySync: { state.cloudSync.retrySync() }
        )
        AppContainer.connectLiveNight(nightActions, to: state.nightOps)
        self.nightActions = nightActions
        let router = AppContainer.router(for: state)
        self.router = router
        monitoring.set(.tab(router.selectedTab))
        router.onTabChange = { monitoring.set(.tab($0)) }
        let nightCamera = NightCameraStore(
            nights: state.nightStore, catalog: state.drinkCatalog, profile: state.profileStore, liveNight: state.liveNight,
            posting: PhotoPostCenter.shared, monitoring: monitoring,
            effects: .init(warmUpServer: { FirebaseManager.shared.warmPostNightPhoto() },
                           photoTaken: { state.photoNudge.photoTaken(on: $0) },
                           playHaptic: { Haptics.shared.play($0) },
                           showToast: { ToastCenter.shared.show($0, for: $1) })
        )
        self.nightCamera = nightCamera
        friendsStore.postingIdentityChanged = { [photoNudge = state.photoNudge] identity in
            nightCamera.postingIdentity = identity
            photoNudge.postingIdentity = identity
        }
        reportNightActive(state.nightStore)
        PhotoPostCenter.shared.monitoring = monitoring
        // The photo feed: every `FeedStore` made from here on listens through it and follows
        // the app's posting queue.
        FeedStore.service = FirebasePhotoService()
        FeedStore.posting = PhotoPostCenter.shared
        WatchBridge.shared.app = state
        // Everything that arrives from outside the screen goes through the Router's one door
        // (`DeepLink`). A URL is the fifth way in: `SipTrackApp` hands it over in `onOpenURL`.
        PushRegistration.onOpen = { [weak router] route in
            router?.open(push: route)
        }
        // A tapped morning notification (WaterReminderManager) opens the check-in.
        MorningCheckIn.onOpen = { [weak router] eventId, preselected in
            router?.open(.morningCheckIn(eventId: eventId, preselected: preselected))
        }
        // Only a night that makes a video gets its morning notification, and a tap opens the video.
        state.reports.makesVideo = { [nightStories, nights = state.nightStore] in
            nightStories.makesVideo(nights.nightReview(for: $0))
        }
        NightReel.onOpen = { [weak router] eventId in
            router?.open(.reel(eventId: eventId))
        }
        IdleNight.onAnswer = { [weak router] eventId, answer in
            router?.open(.idleNight(eventId: eventId, answer: answer))
        }
        // Lock-screen buttons. iOS runs these in a background launch and ends it
        // when the intent returns, so each one waits for the lock screen and the
        // push server to hear about the change first.
        LiveActivityActions.openCamera = { [weak router] eventId in
            router?.open(.camera(eventId: eventId))
        }
        // Not before the phone's first unlock after a restart: the night isn't read
        // yet, and the log would land in an empty list and be lost.
        LiveActivityActions.addDrink = { [weak state] eventId, drinkTypeId in
            guard let state, state.localDataReady else { return }
            let name = state.drinkCatalog.allDrinkTypes.first { $0.id == drinkTypeId }?.name ?? "Drink"
            LiveActivityManager.shared.alertOnNextUpdate("\(name) added")
            state.nightOps.addDrink(eventId: eventId, drinkTypeId: drinkTypeId)
            await LiveActivityManager.shared.flush()
            await LiveActivityActions.showActionBriefly()
        }
        LiveActivityActions.addWater = { [weak state] eventId in
            guard let state, state.localDataReady else { return }
            LiveActivityManager.shared.alertOnNextUpdate("Water added")
            state.nightOps.addWater(eventId: eventId)
            await LiveActivityManager.shared.flush()
            await LiveActivityActions.showActionBriefly()
        }
    }

    /// Keeps the Crashlytics key "night_active" in step with the nights: set now, and again
    /// after each change that could move it (setting it to the value it has changes nothing).
    private func reportNightActive(_ nights: NightStore) {
        let active = withObservationTracking { nights.activeEvent != nil } onChange: { [weak self] in
            // Told before the change is stored: read the nights once it is.
            Task { @MainActor in self?.reportNightActive(nights) }
        }
        monitoring.set(.nightActive(active))
    }

    /// The live night's changes on `actions`, through the night log: each with its effects.
    private static func connectLiveNight(_ actions: NightActions, to ops: NightOperations) {
        actions.deleteLog = { item in
            switch item {
            case .drink(let entry): ops.deleteEntry(entry.id)
            case .water(let entry): ops.deleteWaterEntry(entry.id)
            case .food(let entry): ops.deleteFoodEntry(entry.id)
            }
        }
        actions.restoreLog = { item in
            switch item {
            case .drink(let entry): ops.restoreEntry(entry)
            case .water(let entry): ops.restoreWaterEntry(entry)
            case .food(let entry): ops.restoreFoodEntry(entry)
            }
        }
        actions.showNotice = { NoticeCenter.shared.show($0) }
        actions.showToast = { ToastCenter.shared.show($0) }
        actions.addDrink = { eventId, drink, size in
            ops.addDrink(eventId: eventId, drinkTypeId: drink.id, volumeOverride: size?.volumeMl,
                         servingSizeLabel: size?.label)
        }
        actions.addWater = { ops.addWater(eventId: $0, volumeMl: $1) }
        actions.addFood = { ops.addFoodEntry(eventId: $0, type: $1) }
        actions.updateDrink = { ops.updateEntry($0) }
        actions.undoDrink = { ops.undoLastEntry() }
        actions.undoWater = { ops.undoLastWaterEntry() }
        actions.endNight = { ops.endEvent($0) }
        actions.isNightEnding = { ops.nightEnding != nil }
    }

    /// A Router connected to this state: its links read the running night and the morning
    /// plans from it, and log into it or end its night. A sign-out that wipes the state
    /// closes the check-in the Router was showing. The Router keeps the state alive; the
    /// state only knows the Router weakly.
    static func router(for state: AppLifecycle) -> Router {
        let router = Router(
            context: {
                DeepLinkContext(
                    activeEventId: state.nightStore.activeEvent?.id,
                    nightsWithMorningPlan: Set(state.reports.morningPlans.keys),
                    checkInEventId: state.reports.morningCheckInEventId()
                )
            },
            night: { command in
                switch command {
                case .logDrink(let eventId, let drinkTypeId):
                    _ = state.nightOps.addDrink(eventId: eventId, drinkTypeId: drinkTypeId)
                case .logWater(let eventId):
                    state.nightOps.addWater(eventId: eventId)
                case .end(let eventId):
                    state.nightOps.endEvent(eventId)
                case .stillOut(let eventId):
                    state.liveNight.stillOut(eventId: eventId)
                }
            }
        )
        state.onReset = { [weak router] in
            router?.pendingCheckIn = nil
        }
        return router
    }
}
