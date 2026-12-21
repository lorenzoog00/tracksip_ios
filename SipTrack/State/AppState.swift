import Foundation
import SwiftUI
import Combine

@MainActor
final class AppState: ObservableObject {

    // MARK: - Published state

    /// Every night, its drinks, water and food, and their "Undo". The views not moved to it
    /// yet read them through the forwarding properties below; a change goes through `nightOps`.
    let nightStore: NightStore
    var events: [NightEvent] { get { nightStore.events } set { nightStore.events = newValue } }
    var entries: [DrinkEntry] { get { nightStore.entries } set { nightStore.entries = newValue } }
    var waterEntries: [WaterEntry] { get { nightStore.waterEntries } set { nightStore.waterEntries = newValue } }
    var foodEntries: [FoodEntry] { get { nightStore.foodEntries } set { nightStore.foodEntries = newValue } }
    /// Coach reports, goals and the drink catalog. AppState still loads them with the phone's
    /// other files and forwards them for the screens that read them here.
    private(set) lazy var coach: CoachStore = CoachStore(
        storage: DataStore.shared, service: FirebaseManager.shared, sources: CoachSources(
            nights: { [weak self] in self?.events ?? [] },
            log: { [nightStore] in nightStore.log(for: $0) },
            drinkTypes: { [weak self] in self?.allDrinkTypes ?? DrinkType.presets },
            profile: { [weak self] in self?.userProfile ?? UserProfile() },
            uid: { [weak self] in self?.currentUserId },
            failed: { [weak self] in self?.reportErrorMessage = $0 },
            deleted: { [weak self] id in self?.push { try await FirebaseManager.shared.deleteCoachReport(reportId: id) } }
        ), reminders: SystemCoachReminders())
    private(set) lazy var challengesStore: ChallengesStore = {
        let store = ChallengesStore(storage: DataStore.shared)
        store.onAdd = { [weak self] goal in self?.push { try await FirebaseManager.shared.pushChallenge(goal) } }
        store.onDelete = { [weak self] id in self?.push { try await FirebaseManager.shared.deleteChallenge(id) } }
        return store
    }()
    private(set) lazy var drinkCatalog: DrinkCatalogStore = {
        let store = DrinkCatalogStore(storage: DataStore.shared, lookup: FirebaseManager.shared)
        store.onSave = { [weak self] type in self?.push { try await FirebaseManager.shared.pushDrinkType(type) } }
        store.onDelete = { [weak self] id in self?.push { try await FirebaseManager.shared.deleteDrinkType(id) } }
        store.onFilled = { Haptics.shared.play(.success) }
        return store
    }()
    var customDrinkTypes: [DrinkType] { get { drinkCatalog.customDrinkTypes } set { drinkCatalog.customDrinkTypes = newValue } }
    /// The profile and the session, forwarded for the screens that still read them here.
    let profileStore: ProfileStore
    let session: SessionStore
    var userProfile: UserProfile { get { profileStore.userProfile } set { profileStore.userProfile = newValue } }
    var challenges: [Challenge] { get { challengesStore.challenges } set { challengesStore.challenges = newValue } }

    var currentUserId: String? { get { session.currentUserId } set { session.currentUserId = newValue } }
    var isRestoringCloudProfile: Bool { session.isRestoringCloudProfile }
    /// False while this phone's files are unread: the app was started before the
    /// first unlock after a restart, when iOS keeps them encrypted. A Live Activity
    /// on the Lock Screen when the battery died makes iOS do exactly that. Every
    /// load then came back empty, and the gate took a long-standing account for a
    /// new one and asked for the weight again (`loadAfterUnlock`).
    @Published private(set) var localDataReady = false
    /// Whether iOS lets the app read its files now.
    private static var protectedDataAvailable: Bool { UIApplication.shared.isProtectedDataAvailable }
    var syncFailed: Bool { get { session.syncFailed } set { session.syncFailed = newValue } }
    var coachReports: [CoachReport] { get { coach.coachReports } set { coach.coachReports = newValue } }
    @Published var reportErrorMessage: String? = nil
    /// Each night's morning plan and old recovery brief. It reads the nights from here.
    let reports: ReportsStore

    /// What runs while a night is live: the tick, the lock screen, the warnings, the reminders.
    let liveNight: LiveNightController

    /// Called when a sign-out wipes this account's data, so a screen that pointed at it
    /// (the morning check-in) closes too. Connected by `AppContainer`.
    var onReset: () -> Void = {}

    // MARK: - Computed

    var allDrinkTypes: [DrinkType] { drinkCatalog.allDrinkTypes }
    var activeEvent: NightEvent? { nightStore.activeEvent }

    // MARK: - Init

    /// The stores are built here, not as default arguments: a default argument is
    /// evaluated outside the main actor, and the stores are main-actor types.
    convenience init() {
        self.init(profile: ProfileStore(storage: DataStore.shared),
                  session: SessionStore(auth: FirebaseAuthService()),
                  reports: ReportsStore(service: FirebaseReportsService(), storage: DataStore.shared),
                  liveNightSystem: SystemLiveNight(), friendsPublishing: FirebaseFriendsPublishing())
    }

    init(profile: ProfileStore, session: SessionStore, reports: ReportsStore, liveNightSystem: any LiveNightSystem,
         friendsPublishing: any FriendsPublishing) {
        let nights = NightStore(storage: DataStore.shared)
        nightStore = nights
        liveNight = LiveNightController(nights: nights, system: liveNightSystem)
        photoNudge = PhotoNudgeStore()
        sharedNight = SharedNightSync(nights: nights, service: friendsPublishing)
        profileStats = ProfileStatsPublisher(nights: nights, sharedNight: sharedNight, service: friendsPublishing)
        profileStore = profile
        self.session = session
        self.reports = reports
        let push = NightOperations.cloudPush { [session] in session.syncFailed = true }
        self.push = push
        nightOps = NightOperations(nights: nights, liveNight: liveNight, sharedNight: sharedNight,
                                   profileStats: profileStats, photoNudge: photoNudge, reports: reports, push: push)
        let sources = NightSources(
            uid: { [weak self] in self?.currentUserId },
            profile: { [weak self] in self?.userProfile ?? UserProfile() },
            drinkTypes: { [weak self] in self?.allDrinkTypes ?? DrinkType.presets })
        nights.sources = sources
        reports.nights = ReportsNights(
            uid: sources.uid, profile: sources.profile, nights: { nights.events }, log: { nights.log(for: $0) },
            drinkTypes: sources.drinkTypes)
        liveNight.isReady = { [weak self] in self?.localDataReady ?? false }
        liveNight.photoNudgeUntil = { [photoNudge] in photoNudge.until(for: $0) }
        photoNudge.cleared = { [liveNight] in liveNight.updateLiveActivity(for: $0) }
        if Self.protectedDataAvailable {
            loadAll()
            localDataReady = true
        } else {
            // Nothing is read, written or scheduled from the empty values a locked
            // phone hands back; the files are read once iOS allows it.
            DataStore.shared.holdsWrites = true
            unlockCancellable = NotificationCenter.default
                .publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.loadAfterUnlock() }
        }
        profileStore.onSave = { [weak self] profile, explicitShareStats in
            Haptics.shared.setEnabled(profile.hapticsEnabled)
            self?.push { try await FirebaseManager.shared.pushProfile(profile, explicitShareStats: explicitShareStats) }
            self?.liveNight.refreshWaterReminder()
        }
        profileStore.onShareStatsChanged = { [profileStats] in profileStats.shareStatsChanged($0) }
        sharedNight.failed = { [weak self] in self?.syncFailed = true }
        // The AI reports switch was just saved (`ProfileStore.setAIReportsEnabled`). Turned off, a
        // queued morning notification would invite them to a plan that AI is now off for.
        profileStore.onAIReportsChanged = { [weak self] enabled in
            if enabled { self?.coach.checkAndGenerateAutoReports() } else { self?.reports.cancelMorningNotifications() }
        }
        session.connect(SessionSync(
            isReady: { [weak self] in self?.localDataReady ?? false },
            pull: { _ in await FirebaseManager.shared.pullUserData() },
            apply: { [weak self] data, full in
                // After sign-in or launch: the profile stats are published once the
                // account's nights are merged (applyCloudData releases the hold).
                if full { self?.profileStats.held = true }
                self?.applyCloudData(data)
            },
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

    private var unlockCancellable: AnyCancellable?

    /// The launch work that reads or changes the night's data: reminders, the BAC
    /// tick, the cloud pull and reports. Runs once the phone's files are read.
    private func startUp() {
        liveNight.appLaunched()
        refreshFromFirebase()
        coach.checkAndGenerateAutoReports()
        reports.syncPendingRecoveries()
        coach.scheduleReminders()
    }

    /// Reads the phone's files once iOS allows it, then does the launch work held
    /// back for it. Called by iOS's "protected data is available" notification and,
    /// in case that one comes after the app is already in front, by every foreground.
    func loadAfterUnlock() {
        guard !localDataReady, Self.protectedDataAvailable else { return }
        unlockCancellable = nil
        loadAll()
        DataStore.shared.holdsWrites = false
        localDataReady = true
        startUp()
    }

    private func resetProfile() {
        liveNight.reset()
        reports.reset()
        DataStore.shared.clearForSignOut()
        nightStore.clear()
        customDrinkTypes = []; challenges = []; coachReports = []
        onReset()
        nightOps.nightEndingClosed()
        profileStore.reset()
        // Bypasses updateUserProfile, so hand Haptics the reset value directly.
        Haptics.shared.setEnabled(userProfile.hapticsEnabled)
    }

    private func loadAll() {
        let ds = DataStore.shared
        nightStore.load()
        customDrinkTypes = ds.loadCustomDrinkTypes()
        profileStore.load()
        challenges       = ds.loadChallenges()
        coachReports     = ds.loadCoachReports()
        reports.load()
    }

    /// A launch's or a sign-in's pull of the account (`SessionStore.refresh`).
    func refreshFromFirebase() {
        session.refresh()
    }

    /// Called on every foreground. A suspended device may have missed incognito being
    /// turned on elsewhere, so shared-night writes are held again until a fresh pull
    /// succeeds (deletes still go out).
    func refreshOnForeground() {
        // In front before the unlock notification reached the app: read the files
        // now. That load runs the full launch pull itself.
        if !localDataReady {
            loadAfterUnlock()
            return
        }
        guard currentUserId != nil else { return }
        sharedNight.hasAppliedCloudData = false
        profileStats.foregrounded()
        session.refreshQuietly()
    }

    // MARK: - Night

    /// Every change to a night and its log, with what each one does beyond the store.
    let nightOps: NightOperations
    /// Set by `AppContainer` (the night's changes report through it); silent in tests.
    var monitoring: any Monitoring { get { nightOps.monitoring } set { nightOps.monitoring = newValue } }

    // MARK: - Friends

    /// The night friends see and the stats card, each kept in step with the nights here.
    let sharedNight: SharedNightSync
    let profileStats: ProfileStatsPublisher

    /// Set by the friends store once the user has a username. Until then nothing is shared;
    /// the profile stats are published as soon as there is one.
    var hasSocialProfile: Bool {
        get { sharedNight.hasUsername }
        set {
            let had = sharedNight.hasUsername
            sharedNight.hasUsername = newValue
            if newValue, !had { profileStats.publish() }
        }
    }
    var hasAppliedCloudData: Bool { sharedNight.hasAppliedCloudData }

    /// "Add photo" on the camera buttons after a drink.
    let photoNudge: PhotoNudgeStore

    // MARK: - Profile

    /// `explicitShareStats`: only the stats switch passes true, so its "on" reaches the
    /// account (`pushProfile` sends an on only then; an off always goes).
    func updateUserProfile(_ profile: UserProfile, explicitShareStats: Bool = false) {
        profileStore.update(profile, explicitShareStats: explicitShareStats)
    }

    // MARK: - Push helper

    /// Sends a change to the account; a failure lights "Sync failed" (`NightOperations.cloudPush`).
    private let push: NightOperations.Push

    func retrySync() {
        syncFailed = false
        sharedNight.resend()
        Task {
            let data = await FirebaseManager.shared.pullUserData()
            applyCloudData(data)
            var failed = false
            let fb = FirebaseManager.shared
            for event in events        { if await !fb.attempt({ try await fb.pushEvent(event) })      { failed = true } }
            for entry in entries       { if await !fb.attempt({ try await fb.pushEntry(entry) })      { failed = true } }
            for dt in customDrinkTypes { if await !fb.attempt({ try await fb.pushDrinkType(dt) })    { failed = true } }
            for ch in challenges       { if await !fb.attempt({ try await fb.pushChallenge(ch) })    { failed = true } }
            let profile = userProfile
            if await !fb.attempt({ try await fb.pushProfile(profile) }) { failed = true }
            if failed { syncFailed = true }
        }
    }

    // MARK: - Cloud sync

    // Called after sign-in: merges cloud data into local storage without wiping local records.
    func applyCloudData(_ data: FirebaseManager.PulledData) {
        guard localDataReady else { return }
        let incognitoChanged = nightStore.mergeCloudEvents(data.events)
        nightStore.mergeCloudEntries(data.entries)

        drinkCatalog.mergeCloud(data.drinkTypes)
        challengesStore.mergeCloud(data.challenges)

        let sharedStatsBefore = userProfile.shareStatsWithFriends
        if let cloud = data.profile {
            profileStore.mergeAccountCopy(cloud)
        } else if data.profileMissing {
            // Only when the server says the account has no profile yet. A read that
            // failed (offline right after a restart, say) proves nothing, and pushing
            // then would merge this phone's values over the account's real ones.
            push { try await FirebaseManager.shared.pushProfile(self.userProfile) }
        }
        // The switch changed on another phone: the doc follows it here too, once the
        // publish below runs.
        if userProfile.shareStatsWithFriends != sharedStatsBefore { profileStats.held = true }

        coach.mergeCloud(data.coachReports)
        liveNight.refreshWaterReminder()
        // Releases any shared-night write held back until now, and deletes the shared
        // night if the merge just made it incognito. A failed or cache-only pull keeps writes
        // held (deletes still go out); refreshOnForeground/retrySync try again.
        if data.succeeded { sharedNight.hasAppliedCloudData = true }
        sharedNight.sync()
        if data.succeeded, let end = liveNight.idleEnd(cloudEvents: data.events, idleEndedIds: data.idleEndedIds) {
            nightOps.endEvent(end.eventId, at: end.at, how: end.how)
        }
        // A night another phone just made incognito comes out of the stats too.
        if incognitoChanged { profileStats.held = true }
        // A stats publish held for this merge (sign-in, launch, a stale foreground, or a
        // night ended before it) goes now. A failed pull keeps it held.
        if profileStats.held { profileStats.publish() }
    }

    /// Off hides everything about calories (Settings).
    var showsCalories: Bool { profileStore.showsCalories }
}
