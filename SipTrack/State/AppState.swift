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
    /// Coach reports, goals and the drink catalog. AppState still loads them with the phone's
    /// other files and forwards them for the screens that read them here.
    private(set) lazy var coach: CoachStore = CoachStore(
        storage: DataStore.shared, service: FirebaseManager.shared, sources: CoachSources(
            nights: { [weak self] in self?.events ?? [] },
            log: { [nightStore] in nightStore.log(for: $0) },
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

    /// The night that just ended, until its "Night over" screen is closed (`NightOverHost`).
    @Published private(set) var nightEnding: NightEnding? = NightEnding.unseen()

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
        sharedNight = SharedNightSync(nights: nights, service: friendsPublishing)
        profileStats = ProfileStatsPublisher(nights: nights, sharedNight: sharedNight, service: friendsPublishing)
        profileStore = profile
        self.session = session
        self.reports = reports
        let sources = NightSources(
            uid: { [weak self] in self?.currentUserId },
            profile: { [weak self] in self?.userProfile ?? UserProfile() },
            drinkTypes: { [weak self] in self?.allDrinkTypes ?? DrinkType.presets })
        nights.sources = sources
        reports.nights = ReportsNights(
            uid: sources.uid, profile: sources.profile, nights: { nights.events }, log: { nights.log(for: $0) },
            drinkTypes: sources.drinkTypes)
        liveNight.isReady = { [weak self] in self?.localDataReady ?? false }
        liveNight.photoNudgeUntil = { [weak self] in self?.photoNudgeUntil(for: $0) }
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
        profileStore.onAIReportsChanged = { [weak self] in self?.aiReportsChanged($0) }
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
        sharedNight.hasAppliedCloudData = false
        profileStats.foregrounded()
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
        sharedNight.ensureEndedCopy()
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
        sharedNight.sync()
        return event
    }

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
    func endEvent(_ id: String, at end: Date = Date(), how: NightEnding.How = .you) {
        updateEvent(id: id) { $0.endTime = end }
        setNightEnding(NightEnding(eventId: id, how: how))
        Haptics.shared.play(.success)
        liveNight.nightEnded()
        WatchBridge.shared.pushState()
        // No night report or recovery brief any more: the morning check-in
        // builds a recovery plan instead.
        reports.scheduleMorningNotification(for: id)
        sharedNight.sync()
        profileStats.publish()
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
        let wasShared = sharedNight.sharedEvent()?.id == id
        let deleted = events.first { $0.id == id }
        nightStore.deleteEvent(id)
        reports.forget(eventId: id)
        liveNight.refreshWaterReminder()
        push { try await FirebaseManager.shared.deleteEvent(id) }
        // The night's plan doc (or old brief) goes with it: a plan holds that
        // morning's symptoms, and a reinstall would otherwise restore it.
        push { try await FirebaseManager.shared.deleteNightRecovery(eventId: id) }
        sharedNight.nightDeleted(deleted, wasShared: wasShared)
        profileStats.publish()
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
        sharedNight.sync()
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
        guard let nudge = photoNudge, nudge.shows(on: event.id, at: Date()), postingIdentity.canPost(during: event)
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
        sharedNight.sync()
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
        sharedNight.sync()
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
        sharedNight.sync()
        liveNight.refreshIdleReminder()
    }

    func deleteFoodEntry(_ id: String) {
        nightStore.deleteFood(id)
        sharedNight.sync()
    }

    func restoreFoodEntry(_ entry: FoodEntry) {
        guard events.contains(where: { $0.id == entry.eventId }), nightStore.restoreFood(entry) else { return }
        sharedNight.sync()
        liveNight.refreshIdleReminder()
    }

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
            endEvent(end.eventId, at: end.at, how: end.how)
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
