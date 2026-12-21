import Foundation
import SwiftUI
import Combine
import UserNotifications

@MainActor
final class AppState: ObservableObject {

    // MARK: - Published state

    /// Set by `AppContainer`; silent in tests.
    var monitoring: any Monitoring = SilentMonitoring()
    /// Every night, its drinks, water and food, and their "Undo". The views not moved to it
    /// yet read them through the forwarding properties below; the effects of a change stay here.
    let nightStore: NightStore
    var events: [NightEvent] { get { nightStore.events } set { nightStore.events = newValue } }
    var entries: [DrinkEntry] { get { nightStore.entries } set { nightStore.entries = newValue } }
    var waterEntries: [WaterEntry] { get { nightStore.waterEntries } set { nightStore.waterEntries = newValue } }
    var foodEntries: [FoodEntry] { get { nightStore.foodEntries } set { nightStore.foodEntries = newValue } }
    var undoEntry: DrinkEntry? { get { nightStore.drinkUndo.entry } set { nightStore.drinkUndo.entry = newValue } }
    var undoWaterEntry: WaterEntry? { get { nightStore.waterUndo.entry } set { nightStore.waterUndo.entry = newValue } }
    /// Coach reports, goals and the drink catalog. AppState still loads them with the phone's
    /// other files and forwards them for the screens that read them here.
    private(set) lazy var coach: CoachStore = CoachStore(
        storage: DataStore.shared, service: FirebaseManager.shared, sources: CoachSources(
            nights: { [weak self] in self?.events ?? [] },
            entries: { [weak self] in self?.entries ?? [] },
            water: { [weak self] in self?.waterEntries ?? [] },
            drinkTypes: { [weak self] in self?.allDrinkTypes ?? DrinkType.presets },
            profile: { [weak self] in self?.userProfile ?? UserProfile() },
            uid: { [weak self] in self?.currentUserId },
            reportReady: { [weak self] in self?.scheduleCoachReportNotification(type: $0, periodLabel: $1) },
            failed: { [weak self] in self?.reportErrorMessage = $0 },
            deleted: { [weak self] id in self?.push { try await FirebaseManager.shared.deleteCoachReport(reportId: id) } }
        ))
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
    var shouldShowAuth: Bool { get { session.shouldShowAuth } set { session.shouldShowAuth = newValue } }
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
    /// Bumped when a photo is saved from outside the night screen (the lock-screen
    /// camera), so an open night screen recounts its photos.
    @Published var nightPhotoRevision = 0
    var coachReports: [CoachReport] { get { coach.coachReports } set { coach.coachReports = newValue } }
    @Published var reportErrorMessage: String? = nil
    /// Each night's morning plan and old recovery brief. It reads the nights from here.
    let reports: ReportsStore

    /// What runs while a night is live, forwarded for the screens not moved to it yet.
    let liveNight: LiveNightController
    var bacTick: Date { get { liveNight.bacTick } set { liveNight.bacTick = newValue } }
    var activeWarnings: [DrinkWarning] { get { liveNight.activeWarnings } set { liveNight.activeWarnings = newValue } }
    var showWaterNudge: Bool { liveNight.showWaterNudge }

    /// The night that just ended, until its "Night over" screen is closed (`NightOverHost`).
    @Published private(set) var nightEnding: NightEnding? = NightEnding.unseen()

    /// Called when a sign-out wipes this account's data, so a screen that pointed at it
    /// (the morning check-in) closes too. Connected by `AppContainer`.
    var onReset: () -> Void = {}

    private var reportsCancellable: AnyCancellable?

    // MARK: - Computed

    var allDrinkTypes: [DrinkType] { drinkCatalog.allDrinkTypes }
    var activeEvent: NightEvent? { nightStore.activeEvent }

    var latestWeeklyReport: CoachReport? { coach.latestWeeklyReport }
    var latestMonthlyReport: CoachReport? { coach.latestMonthlyReport }

    var visibleEvents: [NightEvent] { nightStore.visibleEvents }

    // MARK: - Init

    /// The stores are built here, not as default arguments: a default argument is
    /// evaluated outside the main actor, and the stores are main-actor types.
    convenience init() {
        self.init(profile: ProfileStore(storage: DataStore.shared),
                  session: SessionStore(auth: FirebaseAuthService()),
                  reports: ReportsStore(service: FirebaseReportsService(), storage: DataStore.shared),
                  liveNightSystem: SystemLiveNight())
    }

    init(profile: ProfileStore, session: SessionStore, reports: ReportsStore, liveNightSystem: any LiveNightSystem) {
        let nights = NightStore(storage: DataStore.shared)
        nightStore = nights
        liveNight = LiveNightController(nights: nights, system: liveNightSystem)
        profileStore = profile
        self.session = session
        self.reports = reports
        nightStore.sources = NightSources(
            uid: { [weak self] in self?.currentUserId },
            profile: { [weak self] in self?.userProfile ?? UserProfile() },
            drinkTypes: { [weak self] in self?.allDrinkTypes ?? DrinkType.presets })
        liveNight.isReady = { [weak self] in self?.localDataReady ?? false }
        liveNight.photoNudgeUntil = { [weak self] in self?.photoNudgeUntil(for: $0) }
        reports.nights = ReportsNights(
            uid: { [weak self] in self?.currentUserId },
            profile: { [weak self] in self?.userProfile ?? UserProfile() },
            nights: { [weak self] in self?.events ?? [] },
            drinks: { [weak self] in self?.entries ?? [] },
            waters: { [weak self] in self?.waterEntries ?? [] },
            foods: { [weak self] in self?.foodEntries ?? [] },
            drinkTypes: { [weak self] in self?.allDrinkTypes ?? DrinkType.presets })
        reportsCancellable = objectWillChange.sink { [weak reports] _ in reports?.nightsChanged() }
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
        profileStore.onShareStatsChanged = { [weak self] in self?.shareStatsChanged($0) }
        profileStore.onAIReportsChanged = { [weak self] in self?.aiReportsChanged($0) }
        session.connect(SessionSync(
            isReady: { [weak self] in self?.localDataReady ?? false },
            pull: { _ in await FirebaseManager.shared.pullUserData() },
            apply: { [weak self] data, full in
                // After sign-in or launch: the profile stats are published once the
                // account's nights are merged (applyCloudData releases the hold).
                if full { self?.profileStatsHeld = true }
                self?.applyCloudData(data)
            },
            afterFullPull: { [weak self] uid in
                self?.checkAndGenerateAutoReports()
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
        hasSocialProfile = false
        lastSentSharedNight = nil
        sharedNightGeneration &+= 1
        hasAppliedCloudData = false
        resetProfileStatsSession()
        resetProfile()
    }

    private var unlockCancellable: AnyCancellable?

    /// The launch work that reads or changes the night's data: reminders, the BAC
    /// tick, the cloud pull and reports. Runs once the phone's files are read.
    private func startUp() {
        liveNight.appLaunched()
        refreshFromFirebase()
        checkAndGenerateAutoReports()
        reports.syncPendingRecoveries()
        scheduleCoachReportReminders()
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
        setNightEnding(nil)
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
        hasAppliedCloudData = false
        // The 90-day window moves with the clock: stats a day old are recomputed once
        // this pull is merged (and written only if a value changed).
        if ProfileStatsPublisher.isStale(checkedAt: profileStatsCheckedAt, now: Date()) {
            profileStatsHeld = true
        }
        session.refreshQuietly()
    }

    // MARK: - Events

    @discardableResult
    func createEvent(
        name: String?,
        drivingMode: Bool,
        bacLimit: Double?,
        targetBAC: Double? = nil,
        startTime: Date = Date(),
        stomachState: StomachState = .empty,
        incognito: Bool? = nil
    ) -> NightEvent {
        // Whole seconds, as the phone stores it: a start with fractions of a second came
        // back different after a relaunch and moved the night's keys (`SharedNight.wholeSecond`).
        let startTime = SharedNight.wholeSecond(startTime)
        // The night friends see until this one replaces it.
        ensureEndedCopy(of: sharedNightEvent())
        // A new night ends the previous night's check-in, notification included.
        reports.cancelMorningNotifications()
        setNightEnding(nil)
        let incognito = Self.resolveIncognito(incognito, profileDefault: userProfile.incognitoByDefault)
        let event = nightStore.createEvent(name: name, drivingMode: drivingMode, bacLimit: bacLimit,
                                           userId: currentUserId, startTime: startTime) {
            $0.incognito = incognito
            $0.stomachState = stomachState
            $0.stomachStateTimestamp = startTime
            $0.targetBAC = targetBAC
        }
        monitoring.event(.nightStarted)
        monitoring.step("night", "event=\(Breadcrumb.short(event.id)) start=\(SharedNight.startMs(ofLocalNight: event.startTime))")
        Haptics.shared.play(.light)
        push { try await FirebaseManager.shared.pushEvent(event) }
        WatchBridge.shared.pushState()
        liveNight.nightStarted(event)
        syncSharedNight()
        return event
    }

    // MARK: - Shared night (friends)

    /// Set by the friends store once the user has a username. Until then nothing is shared.
    @Published var hasSocialProfile = false {
        // The profile stats wait for a username like the shared night does.
        didSet { if hasSocialProfile, !oldValue { publishProfileStats() } }
    }
    /// Whether night photos may post, for the cameras: unknown until my profile has
    /// answered (photos may post meanwhile), then whether there is a username. Set by the
    /// friends store (`FriendsStore.postingIdentity`).
    @Published var postingIdentity: PostingIdentity = .unknown {
        // Known to have no username: nothing would post, so no "Add photo".
        didSet {
            if !postingIdentity.mayPost, let nudge = photoNudge {
                setPhotoNudge(nil)
                liveNight.updateLiveActivity(for: nudge.eventId)
            }
        }
    }
    /// "Add photo" on the camera buttons after a drink (`PhotoNudge`): the Live Activity's
    /// and the tab bar's. Cleared when it runs out or a photo is taken on that night.
    @Published private(set) var photoNudge: PhotoNudge?
    private var photoNudgeExpiry: Task<Void, Never>?
    /// What was last written to `shared_nights/{uid}`; nil after incognito so the whole
    /// night is re-sent when incognito turns off.
    private var lastSentSharedNight: SharedNight?

    /// Bumped by every shared-night write/delete. `FirebaseManager.attempt` retries for
    /// seconds, so an older operation must not land after a newer one (a retried write
    /// recreating an incognito night, or a late ack overwriting `lastSentSharedNight`).
    private var sharedNightGeneration = 0

    /// False until a successful server pull has been merged since launch, sign-in or the
    /// last foreground. Until then a local night can still say "not incognito" when
    /// another device already turned incognito on, so shared-night writes wait (deletes
    /// may go ahead).
    private(set) var hasAppliedCloudData = false

    /// The night friends see: the active one, else the most recently ended one.
    private func sharedNightEvent() -> NightEvent? {
        if let active = activeEvent { return active }
        return events
            .filter { $0.userId == currentUserId && $0.endTime != nil }
            .max { ($0.endTime ?? .distantPast) < ($1.endTime ?? .distantPast) }
    }

    /// Deletes `shared_nights/{uid}` and, given the night's start, that night's ended
    /// copy. Earlier nights' copies stay on friends' feeds.
    private func deleteSharedNightRemotely(startedAt: Date?) {
        sharedNightGeneration &+= 1
        let gen = sharedNightGeneration
        lastSentSharedNight = nil
        push {
            guard self.sharedNightGeneration == gen else { return }
            try await FirebaseManager.shared.deleteSharedNight(startedAt: startedAt)
        }
    }

    /// Takes one ended night's copy off friends' feeds. Not tied to the generation: a
    /// later write of another night must not cancel it.
    private func deleteEndedSharedNightRemotely(_ event: NightEvent) {
        guard event.endTime != nil, event.userId == currentUserId else { return }
        let startedAt = event.startTime
        push { try await FirebaseManager.shared.deleteEndedSharedNight(startedAt: startedAt) }
    }

    /// The night as friends see it; nil once expired (not worth writing: friends hide it).
    private func unexpiredSharedNight(for event: NightEvent) -> SharedNight? {
        let log = nightStore.log(for: event)
        let built = SharedNight.build(
            event: event, entries: log.entries, drinkTypes: allDrinkTypes,
            points: NightStats.timeline(log, drinkTypes: allDrinkTypes, profile: userProfile)
        )
        return built.expiresAt > Date() ? built : nil
    }

    /// Before a new night replaces it in the main doc, makes sure the outgoing ended
    /// night's copy exists: its last write may never have gone out (ended before the
    /// first cloud pull was merged, or superseded). Writes only the copy, so it is
    /// idempotent, and is not tied to the generation so the new night's first sync
    /// cannot cancel it. Same conditions as a normal write: a username, cloud data
    /// merged (so a stale "not incognito" can't leak), not incognito, not expired.
    private func ensureEndedCopy(of event: NightEvent?) {
        guard let event, event.endTime != nil, !event.isIncognito,
              event.userId == currentUserId, hasSocialProfile, hasAppliedCloudData,
              let night = unexpiredSharedNight(for: event) else { return }
        push { try await FirebaseManager.shared.writeEndedSharedNight(night) }
    }

    /// Syncs the active night (or, with none active, the most recently ended one so its
    /// story is written once more with `ended_at`). Incognito deletes and never writes.
    func syncSharedNight() {
        let event = sharedNightEvent()

        var night: SharedNight?
        if let event, !event.isIncognito {
            night = unexpiredSharedNight(for: event)
        }

        switch SharedNightSync.action(isIncognito: event?.isIncognito, night: night, lastSent: lastSentSharedNight, hasUsername: hasSocialProfile) {
        case .write(let toSend):
            // applyCloudData calls this again once the first pull is merged.
            guard hasAppliedCloudData else { return }
            sharedNightGeneration &+= 1
            let gen = sharedNightGeneration
            push {
                // Checked inside the retried closure, so a superseded write stops retrying.
                guard self.sharedNightGeneration == gen else { return }
                try await FirebaseManager.shared.writeSharedNight(toSend)
                guard self.sharedNightGeneration == gen else { return }
                self.lastSentSharedNight = toSend
            }
        case .delete:
            // Incognito on the shared night: it and its ended copy go.
            deleteSharedNightRemotely(startedAt: event?.startTime)
        case .none:
            break
        }
    }

    // MARK: - Profile stats (friends)

    /// What this session last wrote, or is writing, to `profile_stats/{uid}`. Nil before
    /// the first write, after a failed write or a delete, and after sign-out, so the
    /// next publish writes again.
    private var lastProfileStats: ProfileStats?
    /// True once a delete went out this session with nothing written since. While
    /// sharing is off, the next publish deletes again until one does (a failed delete,
    /// or a doc another phone wrote, is caught at the next launch or sign-in).
    private var profileStatsDeleted = false
    /// Bumped by every profile-stats write and delete, and on sign-out. `attempt` retries
    /// for seconds, so a superseded write must not land after the delete that replaced
    /// it, or after sign-out.
    private var profileStatsGeneration = 0
    /// When the stats were last computed (written or found unchanged).
    private var profileStatsCheckedAt: Date?
    /// A publish waiting for a server pull to be merged. Released in applyCloudData.
    private var profileStatsHeld = false

    /// "Show my stats to friends" was just saved (`ProfileStore.setShareStatsWithFriends`).
    /// Off deletes `profile_stats/{uid}` and stops publishing; on publishes now. Either way
    /// the network work runs in the background.
    private func shareStatsChanged(_ on: Bool) {
        guard let uid = currentUserId else { return }
        if on {
            publishProfileStats()
        } else {
            deleteProfileStatsRemotely(uid: uid)
        }
    }

    /// Recomputes the stats friends see from this phone's nights and writes them if a
    /// value changed. Never blocks: the write runs in a Task, and nothing awaits it.
    /// With sharing off it only makes sure the doc is gone.
    func publishProfileStats() {
        guard let uid = currentUserId else { return }
        let enabled = userProfile.shareStatsWithFriends
        guard enabled else {
            // Deleting early is always safe, so a delete doesn't wait for the pull.
            profileStatsHeld = false
            if !profileStatsDeleted { deleteProfileStatsRemotely(uid: uid) }
            return
        }
        // Like the shared night: nothing is shared before a username (hasSocialProfile's
        // didSet publishes once there is one).
        guard hasSocialProfile else { return }
        // Held, like shared-night writes, until a server pull is merged. Until then this
        // phone's "on" may be stale (a new phone or a reinstall says on before the
        // account's off arrives), a night another phone made incognito can still look
        // public here, and a new install has no nights yet and would publish zeros.
        guard hasAppliedCloudData else {
            profileStatsHeld = true
            return
        }
        guard let memberSince = FirebaseManager.shared.accountCreationDate() else { return }
        profileStatsHeld = false
        let now = Date()
        profileStatsCheckedAt = now
        let nights = NightSummary.summaries(
            events: events, entries: entries, waterEntries: waterEntries,
            drinkTypes: allDrinkTypes, userId: uid
        )
        let stats = ProfileStats.compute(nights: nights, memberSince: memberSince, now: now)
        guard ProfileStatsPublisher.shouldWrite(new: stats, last: lastProfileStats, enabled: enabled) else { return }

        profileStatsGeneration &+= 1
        let gen = profileStatsGeneration
        lastProfileStats = stats
        profileStatsDeleted = false
        Task {
            let fb = FirebaseManager.shared
            let ok = await fb.attempt {
                // Checked inside the retried closure, so a superseded write stops retrying.
                guard self.profileStatsGeneration == gen else { return }
                try await fb.writeProfileStats(stats, uid: uid)
            }
            // Not written: the next publish tries again.
            if !ok, self.profileStatsGeneration == gen { self.lastProfileStats = nil }
        }
    }

    private func deleteProfileStatsRemotely(uid: String) {
        profileStatsGeneration &+= 1
        let gen = profileStatsGeneration
        lastProfileStats = nil
        profileStatsDeleted = true
        profileStatsHeld = false
        Task {
            let fb = FirebaseManager.shared
            let ok = await fb.attempt {
                guard self.profileStatsGeneration == gen else { return }
                try await fb.deleteProfileStats(uid: uid)
            }
            // Still owed: the next publish deletes again.
            if !ok, self.profileStatsGeneration == gen { self.profileStatsDeleted = false }
        }
    }

    /// Sign-out: stops any write or delete still retrying and forgets what was sent, so
    /// the next account starts clean.
    private func resetProfileStatsSession() {
        profileStatsGeneration &+= 1
        lastProfileStats = nil
        profileStatsDeleted = false
        profileStatsCheckedAt = nil
        profileStatsHeld = false
    }

    // MARK: - The live night, forwarded for the screens not moved to LiveNightController yet

    func refreshLiveState() { liveNight.refreshLiveState() }
    func refreshWaterReminder() { liveNight.refreshWaterReminder() }
    func stillOut(eventId: String) { liveNight.stillOut(eventId: eventId) }
    func dismissWarnings() { liveNight.dismissWarnings() }
    func dismissWaterNudge() { liveNight.dismissWaterNudge() }
    func quickPicks(for eventId: String, among drinkTypes: [DrinkType]) -> [DrinkType] {
        liveNight.quickPicks(for: eventId, among: drinkTypes)
    }

    func endEvent(_ id: String, at end: Date = Date(), how: NightEnding.How = .you) {
        updateEvent(id: id) { $0.endTime = end }
        setNightEnding(NightEnding(eventId: id, how: how))
        Haptics.shared.play(.success)
        liveNight.nightEnded()
        WatchBridge.shared.pushState()
        // No night report or recovery brief any more: the morning check-in
        // builds a recovery plan instead.
        reports.scheduleMorningNotification(for: id)
        syncSharedNight()
        publishProfileStats()
    }

    private func setNightEnding(_ ending: NightEnding?) {
        nightEnding = ending
        NightEnding.saveUnseen(ending)
    }

    /// Its screen is on: the next launch doesn't play it again.
    func nightEndingPlayed() {
        NightEnding.saveUnseen(nil)
    }

    func nightEndingClosed() {
        setNightEnding(nil)
    }

    /// nil means the caller didn't choose (Watch, intents): use the profile default.
    nonisolated static func resolveIncognito(_ explicit: Bool?, profileDefault: Bool) -> Bool {
        explicit ?? profileDefault
    }

    // MARK: - Coach reminders

    func scheduleCoachReportReminders() {
        let center = UNUserNotificationCenter.current()

        let weeklyContent = UNMutableNotificationContent()
        weeklyContent.title = "Weekly Report Ready"
        weeklyContent.body = "Your weekly health analysis is available in Coach."
        weeklyContent.sound = .default
        var weeklyComps = DateComponents()
        weeklyComps.weekday = 2
        weeklyComps.hour = 9
        weeklyComps.minute = 0
        let weeklyReq = UNNotificationRequest(
            identifier: "siptrack.coach-weekly-reminder",
            content: weeklyContent,
            trigger: UNCalendarNotificationTrigger(dateMatching: weeklyComps, repeats: true)
        )
        center.add(weeklyReq)

        let monthlyContent = UNMutableNotificationContent()
        monthlyContent.title = "Monthly Review Ready"
        monthlyContent.body = "Your monthly health review is available in Coach."
        monthlyContent.sound = .default
        var monthlyComps = DateComponents()
        monthlyComps.day = 1
        monthlyComps.hour = 9
        monthlyComps.minute = 30
        let monthlyReq = UNNotificationRequest(
            identifier: "siptrack.coach-monthly-reminder",
            content: monthlyContent,
            trigger: UNCalendarNotificationTrigger(dateMatching: monthlyComps, repeats: true)
        )
        center.add(monthlyReq)
    }

    private func scheduleCoachReportNotification(type: ReportType, periodLabel: String) {
        let content = UNMutableNotificationContent()
        switch type {
        case .weekly:
            content.title = "Weekly Report Ready"
            content.body = "\(periodLabel) — your AI health analysis is ready in Coach."
        case .monthly:
            content.title = "Monthly Review Ready"
            content.body = "\(periodLabel) — your monthly AI health review is ready."
        case .comparison:
            return
        }
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(identifier: "siptrack.coach-\(UUID().uuidString)", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - Coach

    /// The AI reports switch was just saved (`ProfileStore.setAIReportsEnabled`).
    private func aiReportsChanged(_ enabled: Bool) {
        if enabled {
            checkAndGenerateAutoReports()
        } else {
            // A queued morning notification would invite them to a plan that
            // AI is now off for.
            reports.cancelMorningNotifications()
        }
    }

    func checkAndGenerateAutoReports() {
        coach.checkAndGenerateAutoReports()
    }

    func updateEventNotes(id: String, notes: String) {
        updateEvent(id: id) { $0.notes = notes }
    }

    func deleteEvent(_ id: String) {
        let wasShared = sharedNightEvent()?.id == id
        let deleted = events.first { $0.id == id }
        nightStore.deleteEvent(id)
        reports.forget(eventId: id)
        liveNight.refreshWaterReminder()
        push { try await FirebaseManager.shared.deleteEvent(id) }
        // The night's plan doc (or old brief) goes with it: a plan holds that
        // morning's symptoms, and a reinstall would otherwise restore it.
        push { try await FirebaseManager.shared.deleteNightRecovery(eventId: id) }
        // Its ended copy goes whether or not it was still the shared night: an earlier
        // night can still be on friends' feeds through it.
        if let deleted { deleteEndedSharedNightRemotely(deleted) }
        if wasShared {
            deleteSharedNightRemotely(startedAt: deleted?.startTime)
            syncSharedNight()
        }
        publishProfileStats()
        // Its queued photos leave the queue (and "Posting…") now; any that may have posted
        // are deleted from the server by the sweep.
        PhotoPostCenter.shared.resume()
    }

    private func updateEvent(id: String, explicitIncognito: Bool = false,
                             mutate: (inout NightEvent) -> Void) {
        guard let updated = nightStore.updateEvent(id: id, mutate: mutate) else { return }
        push { try await FirebaseManager.shared.pushEvent(updated, explicitIncognito: explicitIncognito) }
    }

    // MARK: - Entries

    /// Returns the new entry's id, for an undo offered somewhere other than the toast.
    @discardableResult
    func addDrink(
        eventId: String,
        drinkTypeId: String,
        quantity: Int = 1,
        comment: String? = nil,
        volumeOverride: Double? = nil,
        abvOverride: Double? = nil,
        servingSizeLabel: String? = nil
    ) -> String {
        let entry = nightStore.addDrink(
            eventId: eventId, drinkTypeId: drinkTypeId, quantity: quantity, comment: comment,
            volumeOverride: volumeOverride, abvOverride: abvOverride, servingSizeLabel: servingSizeLabel
        )
        monitoring.event(.drinkLogged)
        Haptics.shared.play(.pourEnd)
        nightStore.drinkUndo.offer(entry)
        liveNight.checkWarnings(afterDrinkOn: eventId)
        // Before the lock screen updates, so its camera button says "Add photo" with it.
        nudgePhoto(afterDrinkOn: eventId)
        liveNight.nightChanged(eventId)
        push { try await FirebaseManager.shared.pushEntry(entry) }
        WatchBridge.shared.pushState()
        syncSharedNight()
        liveNight.refreshIdleReminder()
        return entry.id
    }

    private func nudgePhoto(afterDrinkOn eventId: String) {
        let incognito = events.first { $0.id == eventId }?.isIncognito ?? true
        guard let nudge = PhotoNudge.after(drinkOn: eventId, activeEventId: activeEvent?.id, incognito: incognito,
                                           identity: postingIdentity, now: Date())
        else { return }
        setPhotoNudge(nudge)
    }

    /// A photo taken on `eventId`'s night: its camera buttons stop saying "Add photo".
    func photoTaken(on eventId: String) {
        guard photoNudge?.eventId == eventId else { return }
        setPhotoNudge(nil)
        liveNight.updateLiveActivity(for: eventId)
    }

    /// Replaces the nudge, and takes it off both camera buttons when it runs out. While the
    /// app is suspended the lock screen checks the time itself whenever it redraws.
    private func setPhotoNudge(_ nudge: PhotoNudge?) {
        photoNudge = nudge
        photoNudgeExpiry?.cancel()
        photoNudgeExpiry = nil
        guard let nudge else { return }
        photoNudgeExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, nudge.until.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self, self.photoNudge == nudge else { return }
            self.photoNudge = nil
            self.liveNight.updateLiveActivity(for: nudge.eventId)
        }
    }

    /// When the lock screen's camera stops saying "Add photo", or nil when it doesn't.
    private func photoNudgeUntil(for event: NightEvent) -> Date? {
        guard let nudge = photoNudge, nudge.shows(on: event.id, at: Date()),
              !event.isIncognito, postingIdentity.mayPost
        else { return nil }
        return nudge.until
    }

    func updateEntry(_ entry: DrinkEntry) {
        nightStore.updateDrink(entry)
        push { try await FirebaseManager.shared.pushEntry(entry) }
        entriesChanged(on: entry.eventId)
    }

    /// Puts a removed drink back as it was: no new-drink buzz, toast or warnings.
    func restoreEntry(_ entry: DrinkEntry) {
        guard events.contains(where: { $0.id == entry.eventId }), nightStore.restoreDrink(entry) else { return }
        push { try await FirebaseManager.shared.pushEntry(entry) }
        entriesChanged(on: entry.eventId)
    }

    /// A drink already in the night changed: the lock screen, watch and friends follow.
    private func entriesChanged(on eventId: String) {
        if activeEvent?.id == eventId {
            // Warnings on screen were worked out with the old drink.
            liveNight.dismissWarnings()
            liveNight.nightChanged(eventId)
        }
        WatchBridge.shared.pushState()
        syncSharedNight()
        liveNight.refreshIdleReminder()
    }

    func deleteEntry(_ id: String) {
        let releasesLatch = liveNight.ceilingLatchReleases(removingEntry: id)
        // Takes its undo toast down with it.
        nightStore.deleteDrink(id)
        push { try await FirebaseManager.shared.deleteEntry(id) }
        // Warnings on screen were computed with the drink in the night.
        liveNight.dismissWarnings()
        // Undoing a drink changes the curve, so the lock screen and the push
        // server need the new one; before this they kept counting the drink.
        if let active = activeEvent {
            if releasesLatch { liveNight.releaseCeilingLatch(eventId: active.id) }
            liveNight.nightChanged(active.id)
        }
        WatchBridge.shared.pushState()
        syncSharedNight()
        liveNight.refreshIdleReminder()
    }

    func undoLastEntry() {
        guard let entry = nightStore.drinkUndo.take() else { return }
        deleteEntry(entry.id)
        Haptics.shared.play(.light)
    }

    func addWater(eventId: String, volumeMl: Double = 250) {
        let entry = nightStore.addWater(eventId: eventId, volumeMl: volumeMl)
        Haptics.shared.play(.light)
        nightStore.waterUndo.offer(entry)
        if activeEvent?.id == eventId {
            liveNight.refreshWaterReminder()
            liveNight.updateLiveActivity(for: eventId)
        }
    }

    func undoLastWaterEntry() {
        guard let entry = nightStore.waterUndo.take() else { return }
        deleteWaterEntry(entry.id)
        Haptics.shared.play(.light)
    }

    func deleteWaterEntry(_ id: String) {
        // Its "added" toast goes with it.
        nightStore.deleteWater(id)
        liveNight.refreshWaterReminder()
        if let active = activeEvent { liveNight.updateLiveActivity(for: active.id) }
    }

    func restoreWaterEntry(_ entry: WaterEntry) {
        guard events.contains(where: { $0.id == entry.eventId }), nightStore.restoreWater(entry) else { return }
        liveNight.refreshWaterReminder()
        if activeEvent?.id == entry.eventId { liveNight.updateLiveActivity(for: entry.eventId) }
    }

    // MARK: - Food

    func addFoodEntry(eventId: String, type: StomachState) {
        nightStore.addFood(eventId: eventId, type: type)
        syncSharedNight()
        liveNight.refreshIdleReminder()
    }

    func deleteFoodEntry(_ id: String) {
        nightStore.deleteFood(id)
        syncSharedNight()
    }

    func restoreFoodEntry(_ entry: FoodEntry) {
        guard events.contains(where: { $0.id == entry.eventId }), nightStore.restoreFood(entry) else { return }
        syncSharedNight()
        liveNight.refreshIdleReminder()
    }

    func foodList(for eventId: String) -> [FoodEntry] { nightStore.food(on: eventId) }

    // MARK: - Profile

    /// `explicitShareStats`: only the stats switch passes true, so its "on" reaches the
    /// account (`pushProfile` sends an on only then; an off always goes).
    func updateUserProfile(_ profile: UserProfile, explicitShareStats: Bool = false) {
        profileStore.update(profile, explicitShareStats: explicitShareStats)
    }

    // MARK: - Push helper

    private func push(_ operation: @escaping () async throws -> Void) {
        Task {
            let ok = await FirebaseManager.shared.attempt(operation)
            if !ok { syncFailed = true }
        }
    }

    func retrySync() {
        syncFailed = false
        lastSentSharedNight = nil
        syncSharedNight()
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
        if userProfile.shareStatsWithFriends != sharedStatsBefore { profileStatsHeld = true }

        coach.mergeCloud(data.coachReports)
        liveNight.refreshWaterReminder()
        // Releases any shared-night write held back until now, and deletes the shared
        // night if the merge just made it incognito. A failed or cache-only pull keeps writes
        // held (deletes still go out); refreshOnForeground/retrySync try again.
        if data.succeeded { hasAppliedCloudData = true }
        syncSharedNight()
        if data.succeeded, let end = liveNight.idleEnd(cloudEvents: data.events, idleEndedIds: data.idleEndedIds) {
            endEvent(end.eventId, at: end.at, how: end.how)
        }
        // A night another phone just made incognito comes out of the stats too.
        if incognitoChanged { profileStatsHeld = true }
        // A stats publish held for this merge (sign-in, launch, a stale foreground, or a
        // night ended before it) goes now. A failed pull keeps it held.
        if profileStatsHeld { publishProfileStats() }
    }

    // MARK: - Night reads, forwarded to NightStore for the screens not moved to it yet

    func currentBAC(for eventId: String) -> Double { nightStore.currentBAC(for: eventId) }
    func totalDrinks(for eventId: String) -> Int { nightStore.totalDrinks(for: eventId) }
    func totalCalories(for eventId: String) -> Double { nightStore.totalCalories(for: eventId) }
    func peakBAC(for event: NightEvent) -> Double { nightStore.peakBAC(for: event) }

    func nightReview(for event: NightEvent, now: Date = .now) -> NightReview {
        nightStore.nightReview(for: event, now: now)
    }

    func drinkWarning(for drinkType: DrinkType, size: ServingSizeOption?, event: NightEvent) -> PendingDrinkWarning? {
        nightStore.drinkWarning(for: drinkType, size: size, event: event)
    }

    /// Off hides everything about calories (Settings).
    var showsCalories: Bool { profileStore.showsCalories }

    /// A report's text as it is shown: without its calories once they are turned off.
    func shownReport(_ text: String) -> String {
        showsCalories ? text : CalorieText.removed(from: text)
    }
}
