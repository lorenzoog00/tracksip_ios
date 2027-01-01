import Foundation
import SwiftUI
import Combine

/// Builds the stores that hold this phone's data and connects them to each other, then runs
/// the app's launch, the first unlock after a restart and the sign-out. Screens read each
/// store from the environment (`appStores`); only the launch gate and the coach's error read
/// this.
@MainActor
@Observable
final class AppLifecycle {

    // MARK: - Stores

    /// Every night, its drinks, water and food, and their "Undo". A change goes through `nightOps`.
    let nightStore: NightStore
    /// Coach reports, goals and the drink catalog, loaded with the phone's other files.
    @ObservationIgnored private(set) lazy var coach: CoachStore = CoachStore(
        storage: storage, service: services.coach, sources: CoachSources(
            nights: { [nightStore] in nightStore.events },
            log: { [nightStore] in nightStore.log(for: $0) },
            drinkTypes: { [weak self] in self?.drinkCatalog.allDrinkTypes ?? DrinkType.presets },
            profile: { [profileStore] in profileStore.userProfile },
            uid: { [session] in session.currentUserId },
            failed: { [weak self] in self?.reportErrorMessage = $0 },
            deleted: { [weak self] id in self?.cloudSync.send { try await $0.deleteCoachReport(reportId: id) } }
        ), reminders: services.coachReminders)
    /// Goals and the drink catalog send their changes to the account through `cloudSync`.
    @ObservationIgnored private(set) lazy var challengesStore = ChallengesStore(storage: storage)
    @ObservationIgnored private(set) lazy var drinkCatalog: DrinkCatalogStore = {
        let store = DrinkCatalogStore(storage: storage, lookup: services.drinkLookup)
        store.onFilled = { Haptics.shared.play(.success) }
        store.beforeDoseChange = { [weak self] type in self?.nightOps.keepDose(of: type) }
        return store
    }()
    /// The account's copy: the push, the merge of a pull, "Retry" and the foreground pull.
    @ObservationIgnored private(set) lazy var cloudSync = CloudSync(
        service: cloudService, push: push, nights: nightStore, catalog: drinkCatalog, challenges: challengesStore,
        profile: profileStore, session: session, coach: coach, liveNight: liveNight, sharedNight: sharedNight,
        profileStats: profileStats, nightOps: nightOps, isReady: { [weak self] in self?.localDataReady ?? false })
    private let cloudService: any CloudSyncService
    /// The phone's files: the app's own, or a test's folder.
    let storage: DataStore
    @ObservationIgnored private let services: AppServices
    /// The one queue every change to the account goes through (`CloudSync.push`).
    @ObservationIgnored private let push: NightOperations.Push
    let profileStore: ProfileStore
    let session: SessionStore

    /// False while this phone's files are unread: the app was started before the
    /// first unlock after a restart, when iOS keeps them encrypted. A Live Activity
    /// on the Lock Screen when the battery died makes iOS do exactly that. Every
    /// load then came back empty, and the gate took a long-standing account for a
    /// new one and asked for the weight again (`loadAfterUnlock`).
    private(set) var localDataReady = false
    /// Whether iOS lets the app read its files now.
    private static var protectedDataAvailable: Bool { UIApplication.shared.isProtectedDataAvailable }
    /// Why the coach's report could not be made, shown once by RootView.
    var reportErrorMessage: String? = nil
    /// Each night's morning plan and old recovery brief. It reads the nights from `nightStore`.
    let reports: ReportsStore

    /// What runs while a night is live: the tick, the lock screen, the warnings, the reminders.
    let liveNight: LiveNightController

    /// Called when a sign-out wipes this account's data, so a screen that pointed at it
    /// (the morning check-in) closes too. Connected by `AppContainer`.
    @ObservationIgnored var onReset: () -> Void = {}

    /// Every change to a night and its log, with what each one does beyond the store. Its
    /// `monitoring` is set by `AppContainer`; silent in tests.
    let nightOps: NightOperations

    /// The night friends see and the stats card, each kept in step with the nights here.
    let sharedNight: SharedNightSync
    let profileStats: ProfileStatsPublisher

    /// "Add photo" on the camera buttons after a drink.
    let photoNudge: PhotoNudgeStore

    /// What the friends store tells the stores here: a username shares the night and the stats.
    var friendsLinks: FriendsLinks {
        FriendsLinks(monitoring: nightOps.monitoring,
                     usernameChanged: { [weak self] in self?.profileStats.usernameChanged($0) },
                     syncNight: { [weak self] in self?.sharedNight.sync() })
    }

    // MARK: - Init

    /// The stores are built here, not as default arguments: a default argument is
    /// evaluated outside the main actor, and the stores are main-actor types.
    init(services: AppServices) {
        self.services = services
        let storage = services.storage
        self.storage = storage
        let profile = ProfileStore(storage: storage)
        let session = SessionStore(auth: services.auth)
        let reports = ReportsStore(service: services.reports, storage: storage)
        let liveNightSystem = services.liveNight
        let friendsPublishing = services.friendsPublishing
        let cloud = services.cloud
        let nights = NightStore(storage: storage)
        nightStore = nights
        liveNight = LiveNightController(nights: nights, system: liveNightSystem)
        photoNudge = PhotoNudgeStore()
        sharedNight = SharedNightSync(nights: nights, service: friendsPublishing)
        profileStats = ProfileStatsPublisher(nights: nights, sharedNight: sharedNight, service: friendsPublishing)
        profileStore = profile
        self.session = session
        self.reports = reports
        cloudService = cloud
        let push = CloudSync.push(cloud, uid: { [session] in session.currentUserId }) { [session] in
            session.syncFailed = true
        }
        self.push = push
        nightOps = NightOperations(nights: nights, liveNight: liveNight, sharedNight: sharedNight,
                                   profileStats: profileStats, photoNudge: photoNudge, reports: reports,
                                   push: push)
        let sources = NightSources(
            uid: { [session] in session.currentUserId },
            profile: { [profile] in profile.userProfile },
            drinkTypes: { [weak self] in self?.drinkCatalog.allDrinkTypes ?? DrinkType.presets })
        nights.sources = sources
        reports.nights = ReportsNights(
            uid: sources.uid, profile: sources.profile, nights: { nights.events }, log: { nights.log(for: $0) },
            drinkTypes: sources.drinkTypes, photos: { NightPhotoStore.assets(eventId: $0).map(\.id) })
        liveNight.isReady = { [weak self] in self?.localDataReady ?? false }
        liveNight.photoNudgeUntil = { [photoNudge] in photoNudge.until(for: $0) }
        photoNudge.cleared = { [liveNight] in liveNight.updateLiveActivity(for: $0) }
        if Self.protectedDataAvailable {
            loadAll()
            localDataReady = true
        } else {
            // Nothing is read, written or scheduled from the empty values a locked
            // phone hands back; the files are read once iOS allows it.
            storage.holdsWrites = true
            unlockCancellable = NotificationCenter.default
                .publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.loadAfterUnlock() }
        }
        profileStore.onSave = { [weak self] profile, explicitShareStats in
            Haptics.shared.setEnabled(profile.hapticsEnabled)
            self?.cloudSync.sendProfile(explicitShareStats: explicitShareStats)
            self?.liveNight.refreshWaterReminder()
            self?.reports.scheduleMemories()
        }
        profileStore.onShareStatsChanged = { [profileStats] in profileStats.shareStatsChanged($0) }
        sharedNight.failed = { [session] in session.syncFailed = true }
        // The AI reports switch was just saved (`ProfileStore.setAIReportsEnabled`). Turned off, a
        // queued morning notification would invite them to a plan that AI is now off for.
        profileStore.onAIReportsChanged = { [weak self] enabled in
            if enabled { self?.coach.checkAndGenerateAutoReports() } else { self?.reports.cancelMorningNotifications() }
        }
        session.connect(SessionSync(
            isReady: { [weak self] in self?.localDataReady ?? false },
            pull: { [cloudService, nights] _ in await CloudSync.pull(cloudService, nights: nights) },
            // Builds `cloudSync` here, which connects the goals and drinks to the account.
            apply: { [weak cloudSync] data, full in cloudSync?.apply(data, full: full) },
            afterFullPull: { [weak self] uid in
                self?.coach.checkAndGenerateAutoReports()
                // Old nights' pending briefs only; new nights get a morning plan from the
                // check-in instead of an automatic brief.
                self?.reports.syncPendingRecoveries()
                self?.reports.restoreMorningPlans(uid: uid)
            },
            signedOut: { [weak self] in self?.clearSignedOutAccount() }
        ))
        session.start()
        if localDataReady { startUp() }
    }

    /// The account signed out: none of its data stays on this phone for the next one.
    private func clearSignedOutAccount() {
        // Photos waiting to post belong to the account that took them: never
        // send them under the next one.
        PhotoPostCenter.shared.signOut()
        // Friends' night photos (and avatars) cached on disk, and the feed's photos
        // kept decoded in memory: none of them stays on this phone for the next account.
        URLCache.shared.removeAllCachedResponses()
        FeedPhotoLoader.shared.removeAll()
        sharedNight.signedOut()
        profileStats.signedOut()
        resetProfile()
    }

    @ObservationIgnored private var unlockCancellable: AnyCancellable?

    /// The launch work that reads or changes the night's data: reminders, the BAC
    /// tick, the cloud pull and reports. Runs once the phone's files are read.
    private func startUp() {
        liveNight.appLaunched()
        session.refresh() // the launch's pull of the account
        coach.checkAndGenerateAutoReports()
        reports.syncPendingRecoveries()
        coach.scheduleReminders()
        reports.scheduleMemories()
    }

    /// Reads the phone's files once iOS allows it, then does the launch work held
    /// back for it. Called by iOS's "protected data is available" notification and,
    /// in case that one comes after the app is already in front, by every foreground.
    func loadAfterUnlock() {
        guard !localDataReady, Self.protectedDataAvailable else { return }
        unlockCancellable = nil
        loadAll()
        storage.holdsWrites = false
        localDataReady = true
        startUp()
    }

    private func resetProfile() {
        liveNight.reset()
        reports.reset()
        storage.clearForSignOut()
        nightStore.clear()
        drinkCatalog.customDrinkTypes = []; challengesStore.challenges = []; coach.coachReports = []
        onReset()
        nightOps.nightEndingClosed()
        profileStore.reset()
        // Bypasses `ProfileStore.update`, so hand Haptics the reset value directly.
        Haptics.shared.setEnabled(profileStore.userProfile.hapticsEnabled)
    }

    private func loadAll() {
        let ds = storage
        nightStore.load()
        drinkCatalog.customDrinkTypes = ds.loadCustomDrinkTypes()
        profileStore.load()
        challengesStore.challenges = ds.loadChallenges()
        coach.coachReports         = ds.loadCoachReports()
        reports.load()
    }
}

extension View {
    /// Every store the screens read, from `app`: the app's root, and a test's screen.
    func appStores(_ app: AppLifecycle) -> some View {
        environment(app)
            .environment(app.nightStore)
            .environment(app.liveNight)
            .environment(app.nightOps)
            .environment(app.photoNudge)
            .environment(app.coach)
            .environment(app.challengesStore)
            .environment(app.drinkCatalog)
            .environment(app.profileStore)
            .environment(app.session)
            .environment(app.reports)
    }
}
