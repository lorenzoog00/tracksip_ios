import Foundation
import SwiftUI
import StoreKit
import Combine
import UserNotifications
import SipTrackActivityKit

/// The check-in RootView presents: a night, and the tile a notification's quick
/// answer pre-selects (nil for a plain tap). One sheet per night, so the night
/// is the identity.
struct PendingCheckIn: Identifiable, Equatable {
    let eventId: String
    let preselected: Symptom?

    var id: String { eventId }
}

@MainActor
final class AppState: ObservableObject {

    // MARK: - Published state

    @Published var events: [NightEvent]      = []
    @Published var entries: [DrinkEntry]     = []
    @Published var waterEntries: [WaterEntry] = []
    @Published var foodEntries: [FoodEntry]  = []
    @Published var customDrinkTypes: [DrinkType] = []
    @Published var userProfile: UserProfile  = UserProfile()
    @Published var challenges: [Challenge]   = []

    @Published var activeWarnings: [DrinkWarning] = []
    @Published var undoEntry: DrinkEntry?    = nil
    @Published var undoWaterEntry: WaterEntry? = nil
    @Published var showWaterNudge: Bool      = false
    @Published var currentUserId: String?    = nil
    /// The welcome is wanted while signed out: at every cold start and after a sign-out.
    /// "Not now" on it sets this false for the rest of the run (`RootScreen.welcome`).
    @Published var shouldShowAuth: Bool      = true
    /// True between signing in and the cloud profile arriving, while it is not
    /// yet known whether this is a returning user or a new one.
    @Published var isRestoringCloudProfile: Bool = false
    /// False while this phone's files are unread: the app was started before the
    /// first unlock after a restart, when iOS keeps them encrypted. A Live Activity
    /// on the Lock Screen when the battery died makes iOS do exactly that. Every
    /// load then came back empty, and the gate took a long-standing account for a
    /// new one and asked for the weight again (`loadAfterUnlock`).
    @Published private(set) var localDataReady = false
    /// Whether iOS lets the app read its files now.
    private static var protectedDataAvailable: Bool { UIApplication.shared.isProtectedDataAvailable }
    @Published var syncFailed: Bool          = false
    @Published var generatingReportForEventId: String? = nil
    /// Set by the lock-screen camera button; RootView consumes it at once.
    @Published var cameraRequest: CameraRequest? = nil
    /// Bumped when a photo is saved from outside the night screen (the lock-screen
    /// camera), so an open night screen recounts its photos.
    @Published var nightPhotoRevision = 0
    /// The tab on screen, switched by the bottom bar (`AppTabBar`).
    @Published var selectedTab: AppTab = .launch
    /// Bumped each time Social is tapped in the bar while it is already showing; the hub
    /// feed answers by popping what it pushed and going back to its top.
    @Published var socialReselect = 0
    /// Bumped each time Nights is tapped in the bar while its root is already showing; the
    /// Nights screen answers by going back to its top.
    @Published var nightsReselect = 0
    @Published var failedReportEventIds: Set<String> = []
    @Published var coachReports: [CoachReport] = []
    @Published var generatingCoachReportId: String? = nil
    @Published var failedCoachReportIds: Set<String> = []
    @Published var nightRecoveries: [NightRecovery] = []
    @Published var generatingRecoveryForEventId: String? = nil
    @Published var failedRecoveryEventIds: Set<String> = []
    @Published var reportErrorMessage: String? = nil

    /// Each night's morning recovery plan, keyed by event id. Final once made.
    @Published var morningPlans: [String: MorningRecord] = [:]
    /// The night whose morning plan is being built right now.
    @Published var buildingMorningPlanFor: String? = nil
    /// Nights whose plan request failed (a retry is allowed).
    @Published var morningPlanFailed: Set<String> = []
    /// Nights a free user checked in for with no plans left this month: the
    /// check-in shows the blurred sample and the upgrade button.
    @Published var morningPlanLocked: Set<String> = []
    /// Nights the server had no plan for (nothing in the photo library fits
    /// that check-in): a friendly "no plan for this one", not an error.
    @Published var morningPlanUnavailable: Set<String> = []
    /// A morning notification was tapped (or the Home card, or the summary's
    /// "Check in"): RootView presents the check-in for this night, with this
    /// tile pre-selected (nil for a plain tap). Setting it back to nil closes it.
    @Published var pendingCheckIn: PendingCheckIn? = nil
    /// `[UTC month: free plans left]`, read through `freeMorningPlansLeft`.
    @Published private var morningAllowance: [String: Int] = [:]

    /// Fires every 10 s while an event is active. All views that show live BAC
    /// read `_ = appState.bacTick` so they recompute in sync.
    @Published var bacTick: Date = Date()

    /// The night just ended with End on its screen, which turns into its summary: that
    /// summary skips the browsing ad, since ending already showed one. Cleared by the summary.
    @Published var justEndedEventId: String? = nil

    /// The night that just ended, until its "Night over" screen is closed (`NightOverHost`).
    @Published private(set) var nightEnding: NightEnding? = NightEnding.unseen()

    /// Set by CreateEventView so RootView pushes the new event immediately.
    @Published var pendingEventRoute: Route? = nil
    /// A friend push without a `kind` (`PushRoute.friends`) was tapped: the tabs switch to
    /// Search, which opens My friends.
    @Published var pendingOpenFriends = false
    /// A friend link (universal or siptrack://u/) was opened: RootView switches to Social,
    /// which presents the add-friend sheet and clears this when it is dismissed.
    @Published var pendingFriendLink: String? = nil
    /// An activity push was tapped (a reaction, comment, reply or mention on a photo, a
    /// friend request or an acceptance): RootView switches to Social, which opens the photo,
    /// the bell's list or the new friend's profile, and clears this.
    @Published var pendingActivity: ActivityOpen? = nil
    /// An update announcement was tapped: `AppStoreTapHost` opens the App Store and clears this.
    @Published var pendingAppStore = false

    let store: StoreManager

    private var undoTask: Task<Void, Never>?
    private var undoWaterTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var bacTimerTask: Task<Void, Never>?
    private var authCancellable: AnyCancellable?
    private var signOutCancellable: AnyCancellable?
    private var cloudRestoreTimeout: Task<Void, Never>?

    // MARK: - Computed

    var allDrinkTypes: [DrinkType] { DrinkType.mergedWith(custom: customDrinkTypes) }
    var isPro: Bool { store.isPro }

    static let freeMonthlyReportLimit = 5

    private func currentMonthKey() -> String {
        let cal = Calendar.current
        let y = cal.component(.year, from: Date())
        let m = cal.component(.month, from: Date())
        return String(format: "%04d-%02d", y, m)
    }

    var freeAiReportsUsedThisMonth: Int {
        guard !isPro else { return 0 }
        let key = currentMonthKey()
        return userProfile.aiReportMonthKey == key ? userProfile.aiReportsUsedThisMonth : 0
    }

    var canGenerateNightReport: Bool {
        isPro || freeAiReportsUsedThisMonth < Self.freeMonthlyReportLimit
    }

    /// Free morning plans left this month (of `MorningCheckIn.freeMonthlyPlans`).
    /// A local count for the UI; the server is the authority, and its
    /// `remaining` overwrites this whenever it sends one.
    var freeMorningPlansLeft: Int {
        MorningCheckIn.freePlansLeft(allowance: morningAllowance, now: Date())
    }

    /// Whether a recovery brief may be requested from the model.
    ///
    /// Unlike the night report, this one has no free allowance: `NightAnalysisCard`
    /// blurs the brief and shows the paywall to anyone who is not Pro, so a brief
    /// generated on the free tier is a model call billed for text the user is never
    /// shown — and the 8am notification then invites them to go and read it.
    nonisolated static func canRequestRecoveryBrief(
        isPro: Bool,
        aiReportsEnabled: Bool,
        signedIn: Bool,
        alreadyRequested: Bool
    ) -> Bool {
        isPro && aiReportsEnabled && signedIn && !alreadyRequested
    }

    /// The BAC the user has asked to stay under tonight: their own ceiling, else the
    /// limit they set for a driving night. Nil when they set neither, which is most
    /// nights, and then nothing fires.
    ///
    /// Deliberately no legal-limit fallback (`userProfile.resolvedBACLimit` and
    /// friends). That fallback is a display concern; a haptic that fires for a
    /// ceiling the user never chose would buzz every night.
    static func ceiling(for event: NightEvent) -> Double? {
        event.targetBAC ?? event.bacLimit
    }

    var activeEvent: NightEvent? {
        events.first { $0.isActive && $0.userId == currentUserId }
    }

    var latestWeeklyReport: CoachReport? {
        coachReports.filter { $0.type == .weekly }.max(by: { $0.createdAt < $1.createdAt })
    }

    var latestMonthlyReport: CoachReport? {
        coachReports.filter { $0.type == .monthly }.max(by: { $0.createdAt < $1.createdAt })
    }

    var visibleEvents: [NightEvent] {
        guard let uid = currentUserId else { return [] }
        let finished = events
            .filter { $0.endTime != nil && $0.userId == uid }
            .sorted { $0.startTime > $1.startTime }
        if isPro { return finished }
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date(timeIntervalSinceNow: -(30 * 24 * 3600))
        return finished.filter { $0.startTime >= cutoff }
    }

    // MARK: - Init

    init(store: StoreManager) {
        self.store = store
        currentUserId = FirebaseManager.shared.currentUserId()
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
        // A tapped morning notification (WaterReminderManager) opens the check-in.
        MorningCheckIn.onOpen = { [weak self] eventId, preselected in
            self?.openMorningCheckIn(eventId: eventId, preselected: preselected)
        }
        IdleNight.onAnswer = { [weak self] eventId, answer in
            self?.answerIdleNight(eventId: eventId, answer: answer)
        }
        // Signing in pulls the account's data down. Clearing it is driven by the
        // explicit sign-out event below, never inferred from a signed-in →
        // signed-out transition: the verification flow makes that exact
        // transition on every sign-up, and treating it as a sign-out wiped the
        // profile and trapped the user on the auth gate.
        authCancellable = FirebaseManager.shared.$isSignedIn
            .receive(on: RunLoop.main)
            .sink { [weak self] isSignedIn in
                self?.currentUserId = FirebaseManager.shared.currentUserId()
                guard isSignedIn else { return }
                // Signing out clears the local profile, so at this instant a
                // returning user is indistinguishable from a brand new one.
                // Hold that question open until the cloud answers it, or the
                // gate sends them to onboarding and a fast typist overwrites
                // the measurements they already had.
                self?.beginCloudRestore()
                self?.refreshFromFirebase()
            }

        signOutCancellable = FirebaseManager.shared.userDidSignOut
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                // Photos waiting to post belong to the account that took them: never
                // send them under the next one.
                PhotoPostCenter.shared.signOut()
                // Friends' night photos (and avatars) cached on disk, and the feed's photos
                // kept decoded in memory: none of them stays on this phone for the next account.
                URLCache.shared.removeAllCachedResponses()
                FeedPhotoLoader.shared.removeAll()
                self?.currentUserId = nil
                self?.hasSocialProfile = false
                self?.lastSentSharedNight = nil
                self?.sharedNightGeneration &+= 1
                self?.hasAppliedCloudData = false
                self?.resetProfileStatsSession()
                self?.resetProfile()
            }
        if localDataReady { startUp() }
    }

    private var unlockCancellable: AnyCancellable?

    /// The launch work that reads or changes the night's data: reminders, the BAC
    /// tick, the cloud pull and reports. Runs once the phone's files are read.
    private func startUp() {
        refreshWaterReminder()
        if let active = activeEvent {
            startBACRefreshTimer(for: active.id)
        }
        refreshFromFirebase()
        checkAndGenerateAutoReports()
        syncPendingRecoveries()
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
        WaterReminderManager.shared.cancel()
        cancelMorningNotifications()
        DataStore.shared.clearAllData()
        events = []; entries = []; waterEntries = []; foodEntries = []
        customDrinkTypes = []; challenges = []; coachReports = []; nightRecoveries = []
        morningPlans = [:]; morningAllowance = [:]; pendingCheckIn = nil
        setNightEnding(nil)
        morningPlanFailed = []; morningPlanLocked = []; morningPlanUnavailable = []
        userProfile = UserProfile()
        // Bypasses updateUserProfile, so hand Haptics the reset value directly.
        Haptics.shared.setEnabled(userProfile.hapticsEnabled)
        shouldShowAuth = true
    }

    private func loadAll() {
        let ds = DataStore.shared
        events           = ds.loadEvents()
        entries          = ds.loadEntries()
        waterEntries     = ds.loadWaterEntries()
        foodEntries      = ds.loadFoodEntries()
        customDrinkTypes = ds.loadCustomDrinkTypes()
        userProfile      = ds.loadUserProfile()
        challenges       = ds.loadChallenges()
        coachReports     = ds.loadCoachReports()
        nightRecoveries  = ds.loadNightRecoveries()
        morningPlans     = ds.loadMorningPlans()
        morningAllowance = ds.loadMorningAllowance()
        // First-launch locale seed — only runs once, before user sets a country.
        if userProfile.countryCode == nil, let detected = LegalBACLimits.detectFromLocale() {
            userProfile.countryCode = detected.countryCode
            userProfile.bacLimit = detected.limit(for: userProfile.driverType)
            DataStore.shared.saveUserProfile(userProfile)
        }
    }

    /// Opens the "new user or returning user?" question, with a deadline.
    ///
    /// Offline, the pull can sit for a long time. Sending a returning user to
    /// onboarding is bad; stranding anyone on a spinner with no way forward is
    /// worse, so the wait is bounded.
    private func beginCloudRestore() {
        isRestoringCloudProfile = true
        cloudRestoreTimeout?.cancel()
        cloudRestoreTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.isRestoringCloudProfile = false
        }
    }

    private func endCloudRestore() {
        cloudRestoreTimeout?.cancel()
        cloudRestoreTimeout = nil
        isRestoringCloudProfile = false
    }

    /// The uid of the cloud pull in flight, if any. The launch refresh, the sign-in
    /// refresh and the foreground re-pull share it, so one pull runs at a time and a cold
    /// launch (init + sign-in sink + didBecomeActive) pulls once.
    private var cloudPullUid: String?
    /// Whether the pull in flight should also do the post-sign-in work.
    private var cloudPullIsFull = false
    /// A refresh for a different account arrived while a pull was in flight.
    private var cloudPullQueued = false

    func refreshFromFirebase() {
        // Merging the cloud into files not read yet would write over them; the pull
        // runs from `loadAfterUnlock` instead.
        guard localDataReady else { return }
        guard let uid = currentUserId else {
            endCloudRestore()
            return
        }
        if let inFlight = cloudPullUid {
            // Same account: the pull in flight answers this too. Another account
            // (switched while it ran): pull again once it lands.
            if inFlight == uid { cloudPullIsFull = true } else { cloudPullQueued = true }
            return
        }
        startCloudPull(uid: uid, full: true)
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
        guard let uid = currentUserId else { return }
        hasAppliedCloudData = false
        // The 90-day window moves with the clock: stats a day old are recomputed once
        // this pull is merged (and written only if a value changed).
        if ProfileStatsPublisher.isStale(checkedAt: profileStatsCheckedAt, now: Date()) {
            profileStatsHeld = true
        }
        guard cloudPullUid == nil else { return }
        startCloudPull(uid: uid, full: false)
    }

    private func startCloudPull(uid: String, full: Bool) {
        cloudPullUid = uid
        cloudPullIsFull = full
        Task {
            let data = await FirebaseManager.shared.pullUserData()
            let wasFull = cloudPullIsFull
            cloudPullUid = nil
            cloudPullIsFull = false
            // Another account's data must never be merged into this one.
            if currentUserId == uid {
                // After sign-in or launch: the profile stats are published once the
                // account's nights are merged (applyCloudData releases the hold).
                if wasFull { profileStatsHeld = true }
                applyCloudData(data)
                if wasFull {
                    // Whatever came back — a profile, no profile, or a pull that
                    // failed — "is this someone new?" is now answerable.
                    endCloudRestore()
                    checkAndGenerateAutoReports()
                    // Old nights' pending briefs only; new nights get a morning
                    // plan from the check-in instead of an automatic brief.
                    syncPendingRecoveries()
                    restoreMorningPlans(uid: uid)
                }
            }
            if cloudPullQueued {
                cloudPullQueued = false
                refreshFromFirebase()
            }
        }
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
        cancelMorningNotifications()
        setNightEnding(nil)
        var event = DataStore.shared.createEvent(name: name, drivingMode: drivingMode, bacLimit: bacLimit, userId: currentUserId, startTime: startTime)
        event.incognito = Self.resolveIncognito(incognito, profileDefault: userProfile.incognitoByDefault)
        event.stomachState = stomachState
        event.stomachStateTimestamp = startTime
        event.targetBAC = targetBAC
        DataStore.shared.updateEvent(event)
        events.append(event)
        PostTrace.log("night", "event=\(PostTrace.short(event.id)) start=\(SharedNight.startMs(ofLocalNight: event.startTime))")
        Haptics.shared.play(.light)
        push { try await FirebaseManager.shared.pushEvent(event) }
        WatchBridge.shared.pushState()
        startBACRefreshTimer(for: event.id)
        startLiveActivity(for: event)
        refreshWaterReminder()
        syncSharedNight()
        return event
    }

    private func startBACRefreshTimer(for eventId: String) {
        bacTimerTask?.cancel()
        bacTimerTask = Task {
            // BAC at the previous tick, for edge detection. Local to this task so it
            // cannot carry over to another event (a new event starts a new task), and
            // empty until the first tick has something to compare against.
            var previousBAC: Double?
            // Whether this night has already fired. Read from disk once, here, and
            // set to true when it fires: the file stays the source of truth across
            // launches, but re-reading it every 10 s would only re-learn a settled
            // fact. No staleness risk: this task is recreated on every launch and
            // every new event, and the one other writer — removing the drink that
            // caused the buzz (`releaseCeilingLatch`) — restarts this task.
            var alreadyFired = hasFiredCeilingCrossing(eventId: eventId)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                bacTick = Date()           // single clock: all views re-render here
                // `try?` swallows the cancellation error, so a cancelled task still
                // reaches this line once. Don't judge a night that was just ended.
                if !Task.isCancelled {
                    let bac = currentBAC(for: eventId)
                    // `previousBAC` is nil only on this night's first observation,
                    // which has nothing to form an edge with and so asks a
                    // different question: has this night been announced? The
                    // persisted latch is the only thing that tells "already
                    // announced" from merely "already above" — resumed above the
                    // ceiling having buzzed stays silent, resumed above it having
                    // never buzzed (an eviction or force-quit mid-climb) buzzes
                    // now, and nothing else ever would. Every later tick is the
                    // plain upward edge.
                    if checkCeilingCrossing(eventId: eventId, from: previousBAC, to: bac, alreadyFired: alreadyFired) {
                        alreadyFired = true
                    }
                    previousBAC = bac
                    // Inside the guard with the crossing check, and handed the BAC
                    // already computed above: recomputing it would run the full
                    // kinetics model and three array filters twice every 10 s, and
                    // a cancelled task's last pass must not update the Live
                    // Activity for a night `endEvent` has just ended.
                    updateLiveActivity(for: eventId, bac: bac)
                }
            }
        }
    }

    /// Whether this night's ceiling-crossed haptic has already played. The file is
    /// the source of truth, so a force-quit and relaunch keeps it latched and
    /// sign-out (which deletes the file) resets it with no extra step.
    ///
    /// A live timer task does hold an in-memory copy: it reads this once at the top
    /// of `startBACRefreshTimer` and latches its own `alreadyFired` when it fires,
    /// rather than re-reading a settled fact every 10 s. That copy can only be
    /// stale in the safe direction — it is seeded from disk, it never un-latches
    /// on its own, and the task is recreated on every launch and every new event —
    /// so a wrong guess means one haptic too few, never one too many. The one
    /// un-latch is removing the drink whose buzz it was: `releaseCeilingLatch`
    /// clears the file and restarts the task, so the copy is re-read.
    func hasFiredCeilingCrossing(eventId: String) -> Bool {
        DataStore.shared.loadCeilingCrossedEventIds().contains(eventId)
    }

    /// Plays the ceiling-crossed haptic the first time BAC is seen at or above the
    /// night's ceiling, and records the night so it never plays again. Returns true
    /// when it fired, so the caller can latch `alreadyFired`. Runs from the 10 s
    /// tick: the banner predicate in ActiveEventView is re-evaluated on every tick,
    /// so firing from there would buzz all night.
    ///
    /// `previousBAC` is nil for this night's first observation, which has no edge to
    /// test and leans on the persisted latch instead; every later tick passes the
    /// previous tick's value and tests a strict upward edge. Both predicates live in
    /// `HapticSpec` so the decision stays testable without hardware.
    private func checkCeilingCrossing(
        eventId: String,
        from previousBAC: Double?,
        to bac: Double,
        alreadyFired: Bool
    ) -> Bool {
        guard let event = events.first(where: { $0.id == eventId }),
              let ceiling = Self.ceiling(for: event) else { return false }
        let fires: Bool
        if let previousBAC {
            fires = HapticSpec.crossingFires(
                previousBAC: previousBAC,
                currentBAC: bac,
                ceiling: ceiling,
                alreadyFired: alreadyFired
            )
        } else {
            fires = HapticSpec.firstObservationFires(
                currentBAC: bac,
                ceiling: ceiling,
                alreadyFired: alreadyFired
            )
        }
        guard fires else { return false }

        Haptics.shared.play(.ceilingCrossed)
        // Local only: never on NightEvent, which syncs to Firestore.
        var fired = DataStore.shared.loadCeilingCrossedEventIds()
        fired.insert(eventId)
        DataStore.shared.saveCeilingCrossedEventIds(fired)
        return true
    }

    private func startLiveActivity(for event: NightEvent) {
        #if DEBUG
        print("🟡 startLiveActivity called for event: \(event.id)")
        #endif
        if #available(iOS 16.2, *) {
            lockScreenCurveKey = nil
            LiveActivityManager.shared.start(
                eventName: event.displayName,
                eventId: event.id,
                quickDrinks: lockScreenQuickDrinks(for: event.id)
            )
        }
    }

    /// The lock-screen buttons: the same drinks, in the same order, as the
    /// picker's QUICK PICKS row. Re-sent on every update, so a logged drink, a new
    /// favourite or a Lock Screen Drinks change reaches the buttons.
    @available(iOS 16.2, *)
    private func lockScreenQuickDrinks(for eventId: String) -> [SipTrackActivityAttributes.QuickDrink] {
        quickPicks(for: eventId, among: allDrinkTypes).map {
            SipTrackActivityAttributes.QuickDrink(id: $0.id, name: $0.name, symbol: $0.sfSymbol)
        }
    }

    /// Pushes the lock-screen state. `bac` is for a caller that has just computed
    /// this night's BAC and can hand it over — the 10 s tick needs it for the
    /// ceiling check anyway, and `currentBAC(for:)` is the full kinetics model plus
    /// three array filters, not worth running twice per tick. Omit it and this
    /// computes its own, which is what the one-off callers (an added drink) do.
    private func updateLiveActivity(for eventId: String, bac: Double? = nil) {
        if #available(iOS 16.2, *) {
            guard let event = events.first(where: { $0.id == eventId }) else { return }
            let resolvedBAC = bac ?? currentBAC(for: eventId)
            let stage = IntoxicationStage.stage(for: resolvedBAC)
            let elapsed = Int(max(0, -event.startTime.timeIntervalSinceNow) / 60)

            var safeToDriveAt: Date? = nil
            if event.drivingMode {
                let limit = BACCalculator.drivingThreshold(limit: event.bacLimit ?? userProfile.resolvedBACLimit)
                if resolvedBAC > limit {
                    // Use the user's profile elimination rate so the lock-screen
                    // countdown matches the in-app DriveWarningBanner exactly.
                    let beta = BACCalculator.eliminationRate(profile: userProfile)
                    let hoursUntilSafe = BACCalculator.hoursToReduceBAC(from: resolvedBAC, to: limit, beta: beta)
                    safeToDriveAt = Date().addingTimeInterval(hoursUntilSafe * 3600)
                }
            }

            let hoursToSober = BACCalculator.hoursToZeroBAC(resolvedBAC, profile: userProfile)
            let soberAt: Date? = hoursToSober > 0 ? Date().addingTimeInterval(hoursToSober * 3600) : nil

            LiveActivityManager.shared.update(
                bac: resolvedBAC,
                drinkCount: totalDrinks(for: eventId),
                stageName: stage.name,
                stageColorHex: stage.colorHex,
                elapsedMinutes: elapsed,
                safeToDriveAt: safeToDriveAt,
                soberAt: soberAt,
                startedAt: event.startTime,
                hydrationBalance: waterEntries.filter { $0.eventId == eventId }.count
                    - totalDrinks(for: eventId),
                currentDrink: latestDrinkForLockScreen(eventId: eventId),
                quickDrinks: lockScreenQuickDrinks(for: eventId),
                photoNudgeUntil: photoNudgeUntil(for: event),
                pushSamples: lockScreenPushSamples(for: event, currentBAC: resolvedBAC)
            )
        }
    }

    private func latestDrinkForLockScreen(eventId: String) -> (name: String, symbol: String, startedAt: Date, minutes: Int)? {
        guard let entry = entries.filter({ $0.eventId == eventId }).max(by: { $0.timestamp < $1.timestamp }),
              let type = allDrinkTypes.first(where: { $0.id == entry.drinkTypeId })
        else { return nil }
        let minutes = type.drinkingMinutes(volumeMl: entry.volumeOverrideMl, quantity: entry.quantity)
        return (type.name, type.sfSymbol, entry.timestamp, max(1, Int(minutes.rounded())))
    }

    /// What the night's curve depends on. The curve is rebuilt and re-sent to the
    /// push server only when this changes, not on every 10 s tick.
    private var lockScreenCurveKey: String?

    /// The projected curve for the push server, or nil when it has not changed
    /// since the last call. Values are what the lock screen shows: BAC plus the
    /// stage name and colour it falls in.
    private func lockScreenPushSamples(for event: NightEvent, currentBAC: Double) -> [[String: Any]]? {
        let eventEntries = entries.filter { $0.eventId == event.id }
        let eventFood = foodEntries.filter { $0.eventId == event.id }
        let key = [
            event.id,
            "\(eventEntries.count)",
            "\(eventEntries.reduce(0.0) { $0 + $1.timestamp.timeIntervalSince1970 + Double($1.quantity) + ($1.volumeOverrideMl ?? 0) })",
            "\(eventFood.count)",
            String(describing: event.stomachState),
            "\(userProfile.weightKg)",
            "\(BACCalculator.profileR(profile: userProfile))",
        ].joined(separator: "|")
        guard key != lockScreenCurveKey else { return nil }
        lockScreenCurveKey = key
        let points = fullNightPoints(for: event, entries: eventEntries, foodEntries: eventFood)
        return BACCalculator.lockScreenSchedule(points, from: Date(), currentBAC: currentBAC).map { point in
            let stage = IntoxicationStage.stage(for: point.bac)
            return [
                "t": point.date.timeIntervalSince1970,
                "b": (point.bac * 100_000).rounded() / 100_000,
                "s": stage.name,
                "c": stage.colorHex,
            ]
        }
    }

    /// The BAC curve for a whole night, shared by the lock screen push and the shared night.
    private func fullNightPoints(for event: NightEvent, entries eventEntries: [DrinkEntry], foodEntries eventFood: [FoodEntry]) -> [BACDataPoint] {
        BACCalculator.bacTimeline(
            entries: eventEntries, drinkTypes: allDrinkTypes, profile: userProfile,
            eventStart: event.startTime, stomachState: event.stomachState ?? .empty,
            stomachStateTimestamp: event.stomachStateTimestamp ?? event.startTime,
            foodEntries: eventFood
        )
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
                updateLiveActivity(for: nudge.eventId)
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

    /// Incognito is sticky across devices: a night incognito in the cloud stays
    /// incognito locally, whatever this device last knew.
    nonisolated static func mergedIncognito(local: Bool?, cloud: Bool?) -> Bool? {
        cloud == true ? true : local
    }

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
        let eventEntries = entries.filter { $0.eventId == event.id }
        let eventFood = foodEntries.filter { $0.eventId == event.id }
        let built = SharedNight.build(
            event: event, entries: eventEntries, drinkTypes: allDrinkTypes,
            points: fullNightPoints(for: event, entries: eventEntries, foodEntries: eventFood)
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

    /// "Show my stats to friends", synced with the account through the profile. On by
    /// default.
    var shareStatsWithFriends: Bool { userProfile.shareStatsWithFriends }

    /// Saves the switch to the profile, which pushes it to the account, so a reinstall
    /// or another phone follows it. Off deletes `profile_stats/{uid}` and stops
    /// publishing; on publishes now. Either way the network work runs in the background.
    func setShareStatsWithFriends(_ on: Bool) {
        guard let uid = currentUserId, on != userProfile.shareStatsWithFriends else { return }
        var profile = userProfile
        profile.shareStatsWithFriends = on
        // The one push allowed to write share_stats_with_friends: true (pushProfile omits
        // an "on" otherwise, so a stale one can't overwrite the account's off).
        updateUserProfile(profile, explicitShareStats: true)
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

    /// Re-reads the clock and pushes the lock screen at once. Called when the app
    /// comes back to the foreground: the 10 s tick is suspended in the background,
    /// so without this the screen showed the time it was left at until the next
    /// tick, and the lock screen kept the last value from before it was locked.
    func refreshLiveState() {
        guard localDataReady else { return }
        bacTick = Date()
        if let active = activeEvent {
            if bacTimerTask == nil { startBACRefreshTimer(for: active.id) }
            updateLiveActivity(for: active.id)
        }
    }

    func endEvent(_ id: String, at end: Date = Date(), how: NightEnding.How = .you) {
        bacTimerTask?.cancel()
        bacTimerTask = nil
        updateEvent(id: id) { $0.endTime = end }
        setNightEnding(NightEnding(eventId: id, how: how))
        Haptics.shared.play(.success)
        if #available(iOS 16.2, *) { LiveActivityManager.shared.end() }
        refreshWaterReminder()
        WatchBridge.shared.pushState()
        // No night report or recovery brief any more: the morning check-in
        // builds a recovery plan instead.
        scheduleMorningNotification(for: id)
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

    /// How a night that came back from the cloud already ended is announced: the server's
    /// idle end reads like this phone's own ("Nothing logged for 7 hours…").
    nonisolated static func cloudEndHow(endedIdle: Bool) -> NightEnding.How {
        endedIdle ? .quiet : .elsewhere
    }

    /// nil means the caller didn't choose (Watch, intents): use the profile default.
    nonisolated static func resolveIncognito(_ explicit: Bool?, profileDefault: Bool) -> Bool {
        explicit ?? profileDefault
    }

    /// Turns incognito on or off for a night. updateEvent(id:) persists locally and
    /// pushes the event (with `incognito`) to Firestore.
    func setIncognito(_ on: Bool, for eventId: String) {
        // The one push allowed to write incognito: false (pushEvent omits it otherwise).
        updateEvent(id: eventId, explicitIncognito: true) { $0.incognito = on }
        // Going incognito deletes the shared night (and clears lastSent); coming back
        // re-sends the whole night.
        syncSharedNight()
        // An earlier night still on friends' feeds through its ended copy goes too. The
        // shared night's own copy was deleted with it above.
        if on, sharedNightEvent()?.id != eventId, let event = events.first(where: { $0.id == eventId }) {
            deleteEndedSharedNightRemotely(event)
        }
        // An incognito night never counts toward the stats friends see.
        publishProfileStats()
        // Turned incognito: its queued photos leave the queue (and "Posting…") now, never
        // to upload.
        PhotoPostCenter.shared.resume()
    }

    // MARK: - AI Report

    private func incrementAiReportUsage() {
        guard !isPro else { return }
        var profile = userProfile
        let key = currentMonthKey()
        if profile.aiReportMonthKey != key {
            profile.aiReportMonthKey = key
            profile.aiReportsUsedThisMonth = 1
        } else {
            profile.aiReportsUsedThisMonth += 1
        }
        updateUserProfile(profile)
    }

    func generateAiReport(for eventId: String) {
        guard userProfile.aiReportsEnabled == true else { return }
        guard canGenerateNightReport, generatingReportForEventId == nil else { return }
        guard let event = events.first(where: { $0.id == eventId }),
              let endTime = event.endTime else { return }
        if event.aiReport?.hasPrefix(ReportAlcoholDose.reportHeading) == true { return }
        let eventEntries = entries.filter { $0.eventId == eventId }
        let eventWater = waterEntries.filter { $0.eventId == eventId }
        let eventFoodEntries = foodEntries.filter { $0.eventId == eventId }
        let dose = ReportAlcoholDose(entries: eventEntries, drinkTypes: allDrinkTypes)

        let timeline = BACCalculator.bacTimeline(
            entries: eventEntries,
            drinkTypes: allDrinkTypes,
            profile: userProfile,
            eventStart: event.startTime
        )
        let peakPoint = timeline.max(by: { $0.bac < $1.bac })
        let peakBAC = peakPoint?.bac ?? 0
        let peakBacTime: String = {
            guard let date = peakPoint?.date else { return "" }
            let f = DateFormatter(); f.timeStyle = .short
            return f.string(from: date)
        }()
        let durationMinutes = Int(event.duration / 60)
        let nightOutcome: String = {
            if dose.grams == 0, dose.missingServings == 0 { return "sober" }
            if dose.missingServings > 0 { return "heavy" }
            if let target = event.targetBAC { return peakBAC <= target ? "solid" : "heavy" }
            return peakBAC <= 0.06 ? "solid" : "heavy"
        }()

        let cals = totalCalories(for: eventId)
        let thirtyDaysAgo = event.startTime.addingTimeInterval(-30 * 24 * 3600)
        let recentDoses = events.filter {
            $0.userId == currentUserId && ($0.endTime ?? .distantFuture) <= event.startTime
            && $0.id != eventId && $0.startTime >= thirtyDaysAgo
        }.map { recent in
            ReportAlcoholDose(entries: entries.filter { $0.eventId == recent.id }, drinkTypes: allDrinkTypes)
        }.filter { $0.missingServings == 0 }
        let dayOfWeekFmt = AppDates.formatter("EEEE")
        let dayOfWeek = dayOfWeekFmt.string(from: event.startTime)
        let currentYear = Calendar.current.component(.year, from: Date())

        var params: [String: Any] = [
            "eventId": eventId,
            "durationMinutes": durationMinutes,
            "peakBac": peakBAC,
            "peakBacTime": peakBacTime,
            "waterMl": eventWater.reduce(0) { $0 + $1.volumeMl },
            "userSex": userProfile.sex.rawValue,
            "userWeightKg": userProfile.weightKg,
            "dayOfWeek": dayOfWeek,
            "stomachState": (event.stomachState ?? .empty).rawValue,
            "foodEntryCount": eventFoodEntries.count,
        ]
        if showsCalories { params["totalCalories"] = cals }
        if let name = event.name { params["eventName"] = name }
        if let birthYear = userProfile.birthYear { params["userAge"] = currentYear - birthYear }
        params["nightOutcome"] = nightOutcome
        params.merge(dose.fields(start: event.startTime, end: endTime)) { _, new in new }
        if !recentDoses.isEmpty, dose.missingServings == 0 {
            params["avgStandardDrinksLast30Days"] = recentDoses.reduce(0) { $0 + $1.standardDrinks } / Double(recentDoses.count)
        }
        if event.drivingMode {
            params["drivingMode"] = true
            params["drivingLimit"] = event.bacLimit ?? userProfile.resolvedBACLimit
        }

        // Tonight's goal (targetBAC)
        if let target = event.targetBAC {
            params["targetBAC"] = target
            let overTarget = timeline.filter { $0.bac >= target }
            params["exceededTarget"]     = !overTarget.isEmpty
            params["minutesOverTarget"]  = overTarget.count * 5
        }

        let eventDisplayName = event.displayName
        generatingReportForEventId = eventId
        failedReportEventIds.remove(eventId)
        Task {
            defer { generatingReportForEventId = nil }
            do {
                try await FirebaseManager.shared.pushEvent(event)
                try await FirebaseManager.shared.requestAiReport(eventId: eventId, data: params)
                var report: String?
                for _ in 0..<15 {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if let fetched = await FirebaseManager.shared.fetchAiReport(eventId: eventId),
                       fetched.hasPrefix(ReportAlcoholDose.reportHeading) {
                        report = fetched
                        break
                    }
                }
                guard let report else {
                    failedReportEventIds.insert(eventId)
                    return
                }
                if let idx = events.firstIndex(where: { $0.id == eventId }) {
                    events[idx].aiReport = report
                    DataStore.shared.updateEvent(events[idx])
                }
                incrementAiReportUsage()
                scheduleReportReadyNotification(eventName: eventDisplayName)
            } catch {
                reportErrorMessage = friendlyAuthError(error)
                failedReportEventIds.insert(eventId)
            }
        }
    }

    private func scheduleReportReadyNotification(eventName: String) {
        let content = UNMutableNotificationContent()
        content.title = "Your night report is ready"
        content.body = "\(eventName) — tap to read your personalized health summary."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(identifier: "siptrack.ai-report", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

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

    // MARK: - Recovery Brief

    private func recoverySeverity(peakBAC: Double, hydration: BACCalculator.HydrationLevel) -> RecoverySeverity {
        if peakBAC >= 0.15 || (peakBAC >= 0.10 && hydration == .none) { return .rough }
        if peakBAC < 0.06 || (peakBAC < 0.08 && hydration == .great) { return .mild }
        return .moderate
    }

    func generateRecoveryBrief(for eventId: String) {
        guard Self.canRequestRecoveryBrief(
            isPro: isPro,
            aiReportsEnabled: userProfile.aiReportsEnabled == true,
            signedIn: currentUserId != nil,
            alreadyRequested: nightRecoveries.contains(where: { $0.id == eventId })
        ) else { return }
        guard let event = events.first(where: { $0.id == eventId }),
              let endTime = event.endTime else { return }

        let evEntries = entries.filter { $0.eventId == eventId }
        guard !evEntries.isEmpty else { return }
        let evWater = waterEntries.filter { $0.eventId == eventId }
        let dose = ReportAlcoholDose(entries: evEntries, drinkTypes: allDrinkTypes)

        let timeline = BACCalculator.bacTimeline(
            entries: evEntries, drinkTypes: allDrinkTypes,
            profile: userProfile, eventStart: event.startTime
        )
        let peakBAC = timeline.max(by: { $0.bac < $1.bac })?.bac ?? 0
        let drinkCount = evEntries.reduce(0) { $0 + $1.quantity }
        let hydration = BACCalculator.hydrationLevel(waterEntries: evWater, drinkCount: drinkCount)
        let severity = recoverySeverity(peakBAC: peakBAC, hydration: hydration)

        let placeholder = NightRecovery(id: eventId, severity: severity, report: nil, createdAt: Date())
        nightRecoveries.append(placeholder)
        DataStore.shared.saveNightRecoveries(nightRecoveries)

        let currentYear = Calendar.current.component(.year, from: Date())
        var requestData: [String: Any] = [
            "userSex": userProfile.sex.rawValue,
            "userWeightKg": userProfile.weightKg,
            "peakBac": peakBAC,
            "waterMl": evWater.reduce(0) { $0 + $1.volumeMl },
        ]
        if showsCalories { requestData["totalCalories"] = totalCalories(for: eventId) }
        requestData.merge(dose.fields(start: event.startTime, end: endTime)) { _, new in new }
        if let birthYear = userProfile.birthYear { requestData["userAge"] = currentYear - birthYear }

        Task {
            generatingRecoveryForEventId = eventId
            failedRecoveryEventIds.remove(eventId)
            defer { generatingRecoveryForEventId = nil }
            let payload: [String: Any] = [
                "status": "pending",
                "created_at": Date().timeIntervalSince1970 * 1000,
                "request_data": requestData
            ]
            do {
                try await FirebaseManager.shared.requestRecoveryBrief(eventId: eventId, data: payload)
                var report: String?
                for _ in 0..<15 {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    report = await FirebaseManager.shared.fetchRecoveryBrief(eventId: eventId)
                    if report != nil { break }
                }
                guard let report else {
                    failedRecoveryEventIds.insert(eventId)
                    return
                }
                if let idx = nightRecoveries.firstIndex(where: { $0.id == eventId }) {
                    nightRecoveries[idx].report = report
                    DataStore.shared.saveNightRecoveries(nightRecoveries)
                }
                // Only once there is something to read. Scheduling this before the
                // request meant a refused quota, a network failure or a timed-out
                // poll still woke the user at 8am for a brief that never arrived.
                scheduleRecoveryNotification(for: event)
            } catch {
                reportErrorMessage = friendlyAuthError(error)
                failedRecoveryEventIds.insert(eventId)
            }
        }
    }

    func syncPendingRecoveries() {
        let pending = nightRecoveries.filter { $0.report == nil }
        guard !pending.isEmpty else { return }
        Task {
            for r in pending {
                guard let report = await FirebaseManager.shared.fetchRecoveryBrief(
                    eventId: r.id
                ) else { continue }
                if let idx = nightRecoveries.firstIndex(where: { $0.id == r.id }) {
                    nightRecoveries[idx].report = report
                    DataStore.shared.saveNightRecoveries(nightRecoveries)
                }
            }
        }
    }

    private func scheduleRecoveryNotification(for event: NightEvent) {
        let cal = Calendar.current
        guard let tomorrow = cal.date(byAdding: .day, value: 1, to: event.startTime) else { return }
        var comps = cal.dateComponents([.year, .month, .day], from: tomorrow)
        comps.hour = 8; comps.minute = 0
        guard let fireDate = cal.date(from: comps), fireDate > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = "Recovery Brief Ready"
        content.body = "\(event.displayName) — your morning recovery guide is ready."
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let req = UNNotificationRequest(
            identifier: "siptrack.recovery-\(event.id)",
            content: content, trigger: trigger
        )
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: - Morning recovery plan

    /// The night the Home check-in card is for, or nil: `MorningCheckIn.checkInEventId`
    /// over this account's nights, with every night that already has a morning plan,
    /// an old night report or an old recovery brief folded into `plannedIds`, so a
    /// morning plan never overwrites an old brief.
    func morningCheckInEventId(now: Date = Date()) -> String? {
        guard let uid = currentUserId else { return nil }
        let mine = events.filter { $0.userId == uid }
        var planned = Set(morningPlans.keys)
        planned.formUnion(nightRecoveries.map(\.id))
        planned.formUnion(mine.filter { $0.aiReport != nil }.map(\.id))
        return MorningCheckIn.checkInEventId(
            events: mine,
            loggedServings: { night in
                ReportAlcoholDose(entries: self.entries.filter { $0.eventId == night.id },
                                  drinkTypes: self.allDrinkTypes).loggedServings
            },
            plannedIds: planned, now: now
        )
    }

    /// A morning notification was tapped or answered: opens that night's check-in
    /// with the tile pre-selected. Only for the night the Home card is for, or a
    /// night whose plan already exists (the check-in then shows the plan). An old
    /// notification for any other night (a newer night started, or more than 48 h
    /// went by) just opens the app.
    func openMorningCheckIn(eventId: String, preselected: Symptom?) {
        let hasPlan = morningPlans[eventId] != nil
        guard hasPlan || morningCheckInEventId() == eventId else { return }
        // The app-open ad would present on the same root and knock the check-in out.
        AdManager.shared.suppressAppOpenAd(for: 30)
        pendingCheckIn = PendingCheckIn(eventId: eventId, preselected: hasPlan ? nil : preselected)
    }

    /// Builds a night's morning plan from the check-in. A plan is final once it
    /// exists, and one request runs at a time.
    func requestMorningPlan(eventId: String, symptoms: Set<Symptom>) {
        guard buildingMorningPlanFor == nil, morningPlans[eventId] == nil, !symptoms.isEmpty,
              let event = events.first(where: { $0.id == eventId }), event.endTime != nil else { return }
        let payload = MorningCheckIn.payload(
            event: event, entries: entries, waters: waterEntries, foods: foodEntries,
            drinkTypes: allDrinkTypes, profile: userProfile, symptoms: symptoms, now: Date()
        )
        buildingMorningPlanFor = eventId
        morningPlanFailed.remove(eventId)
        morningPlanLocked.remove(eventId)
        morningPlanUnavailable.remove(eventId)
        Task {
            defer { buildingMorningPlanFor = nil }
            var response: MorningCheckIn.Response?
            var failure: Error?
            do {
                response = try await FirebaseManager.shared.requestMorningPlan(eventId: eventId, payload: payload)
            } catch {
                failure = error
            }
            switch MorningCheckIn.outcome(for: failure, response: response) {
            case .ready(let record):
                storeMorningPlan(record)
                spendFreeMorningPlan(remaining: response?.remaining)
            case .poll:
                // Another request for this night is still being built.
                for _ in 0..<15 {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if let record = await FirebaseManager.shared.fetchMorningPlan(eventId: eventId) {
                        storeMorningPlan(record)
                        spendFreeMorningPlan(remaining: nil)
                        return
                    }
                }
                morningPlanFailed.insert(eventId)
            case .locked:
                if isPro {
                    // Pro has no free allowance to run out of. A refusal then is
                    // the shared monthly budget: a failure, never the paywall.
                    morningPlanFailed.insert(eventId)
                } else {
                    setFreeMorningPlansLeft(0)
                    morningPlanLocked.insert(eventId)
                }
            case .unavailable:
                morningPlanUnavailable.insert(eventId)
            case .failed:
                morningPlanFailed.insert(eventId)
            }
        }
    }

    /// Re-reads a night's plan doc, e.g. to pick up a photo that was still being
    /// generated when the plan arrived.
    func refreshMorningPlan(eventId: String) async {
        guard let record = await FirebaseManager.shared.fetchMorningPlan(eventId: eventId) else { return }
        // Stored dates lose their milliseconds, so compare what can change.
        if let stored = morningPlans[eventId], stored.plan == record.plan, stored.safety == record.safety {
            return
        }
        storeMorningPlan(record)
    }

    /// Brings back this account's recent plans after a reinstall or on a new
    /// phone. `morningPlans` lives on the device only, so without this past
    /// plans vanish and the latest night can offer its check-in again. Runs
    /// after the full pull has merged the nights; a plan already here stays.
    private func restoreMorningPlans(uid: String) {
        Task {
            let window = TimeInterval(MorningCheckIn.restoreWindowDays) * 24 * 60 * 60
            let cloud = await FirebaseManager.shared.pullMorningPlans(
                uid: uid, since: Date().addingTimeInterval(-window))
            // Another account's plans must never land in this one.
            guard currentUserId == uid, !cloud.isEmpty else { return }
            let merged = MorningCheckIn.mergedPlans(
                local: morningPlans, cloud: cloud, nights: Set(events.map(\.id)))
            guard merged.count > morningPlans.count else { return }
            morningPlans = merged
            DataStore.shared.saveMorningPlans(morningPlans)
        }
    }

    private func storeMorningPlan(_ record: MorningRecord) {
        morningPlans[record.id] = record
        DataStore.shared.saveMorningPlans(morningPlans)
        morningPlanFailed.remove(record.id)
        morningPlanLocked.remove(record.id)
        morningPlanUnavailable.remove(record.id)
        cancelMorningNotification(eventId: record.id)
    }

    /// After a plan arrives: the server's count wins when it sends one;
    /// otherwise a free user has one plan fewer.
    private func spendFreeMorningPlan(remaining: Int?) {
        if let remaining {
            setFreeMorningPlansLeft(remaining)
        } else if !isPro {
            setFreeMorningPlansLeft(freeMorningPlansLeft - 1)
        }
    }

    private func setFreeMorningPlansLeft(_ left: Int) {
        morningAllowance = MorningCheckIn.allowance(left: left, now: Date())
        DataStore.shared.saveMorningAllowance(morningAllowance)
    }

    /// Schedules the morning notification for a night that just ended, only when
    /// a plan can really be built and the night wasn't light
    /// (`MorningCheckIn.shouldNotify`).
    private func scheduleMorningNotification(for eventId: String) {
        guard let event = events.first(where: { $0.id == eventId }), let end = event.endTime,
              MorningCheckIn.notificationDate(nightEnd: end, now: Date()) != nil else { return }
        let dose = ReportAlcoholDose(entries: entries.filter { $0.eventId == eventId }, drinkTypes: allDrinkTypes)
        guard MorningCheckIn.shouldNotify(
            standardDrinks: dose.standardDrinks, missingServings: dose.missingServings,
            signedIn: currentUserId != nil, aiEnabled: userProfile.aiReportsEnabled == true,
            isPro: isPro, freePlansLeft: freeMorningPlansLeft
        ) else { return }
        UNUserNotificationCenter.current().add(MorningCheckIn.notificationRequest(eventId: eventId, nightEnd: end))
    }

    /// Removes one night's morning notification, queued or already delivered.
    private func cancelMorningNotification(eventId: String) {
        let id = MorningCheckIn.notificationId(eventId: eventId)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    /// Removes every morning notification, queued or delivered: a new night
    /// started (or the account changed), so no earlier night gets a check-in.
    private func cancelMorningNotifications() {
        Task {
            let center = UNUserNotificationCenter.current()
            let prefix = MorningCheckIn.notificationPrefix
            let pending = await center.pendingNotificationRequests()
                .map(\.identifier).filter { $0.hasPrefix(prefix) }
            if !pending.isEmpty { center.removePendingNotificationRequests(withIdentifiers: pending) }
            let delivered = await center.deliveredNotifications()
                .map(\.request.identifier).filter { $0.hasPrefix(prefix) }
            if !delivered.isEmpty { center.removeDeliveredNotifications(withIdentifiers: delivered) }
        }
    }

    // MARK: - Coach

    func setAIReportsEnabled(_ enabled: Bool) {
        guard userProfile.aiReportsEnabled != enabled else { return }
        var profile = userProfile
        profile.aiReportsEnabled = enabled
        updateUserProfile(profile)
        if enabled {
            checkAndGenerateAutoReports()
        } else {
            // A queued morning notification would invite them to a plan that
            // AI is now off for.
            cancelMorningNotifications()
        }
    }

    func checkAndGenerateAutoReports() {
        guard userProfile.aiReportsEnabled == true else { return }
        guard currentUserId != nil else { return }
        let cal = Calendar(identifier: .iso8601)
        let now = Date()

        guard let prevWeekDate = cal.date(byAdding: .weekOfYear, value: -1, to: now) else { return }
        let weekId = weeklyReportId(for: prevWeekDate)
        if !coachReports.contains(where: { $0.id == weekId }) {
            guard let weekStart = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: prevWeekDate)),
                  let weekEnd = cal.date(byAdding: .day, value: 7, to: weekStart) else { return }
            let hasNights = events.contains { $0.endTime != nil && $0.startTime >= weekStart && $0.startTime < weekEnd }
            if hasNights { generateWeeklyReport(for: prevWeekDate) }
        }

        guard let prevMonth = cal.date(byAdding: .month, value: -1, to: now) else { return }
        let y = cal.component(.year, from: prevMonth)
        let m = cal.component(.month, from: prevMonth)
        let monthId = "monthly-\(y)-\(String(format: "%02d", m))"
        if !coachReports.contains(where: { $0.id == monthId }) {
            let comps = DateComponents(year: y, month: m, day: 1)
            guard let monthStart = cal.date(from: comps),
                  let monthEnd = cal.date(byAdding: .month, value: 1, to: monthStart) else { return }
            let hasNights  = events.contains { $0.endTime != nil && $0.startTime >= monthStart && $0.startTime < monthEnd }
            if hasNights { generateMonthlyReport(year: y, month: m) }
        }
    }

    private func weeklyReportId(for date: Date) -> String {
        let cal = Calendar(identifier: .iso8601)
        let year = cal.component(.yearForWeekOfYear, from: date)
        let week = cal.component(.weekOfYear, from: date)
        return "weekly-\(year)-W\(String(format: "%02d", week))"
    }

    private func generateWeeklyReport(for refDate: Date = Date()) {
        guard userProfile.aiReportsEnabled == true else { return }
        guard currentUserId != nil else { return }
        let cal = Calendar(identifier: .iso8601)
        let now = Date()
        guard let weekStart = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: refDate)),
              let weekEnd   = cal.date(byAdding: .day, value: 7, to: weekStart) else { return }
        let reportId  = weeklyReportId(for: refDate)

        guard !coachReports.contains(where: { $0.id == reportId }) else { return }

        let data = buildWeeklyData(from: weekStart, to: weekEnd)
        guard !data.isEmpty else { return }

        let fmt = AppDates.formatter(dateStyle: .medium, timeStyle: .none)
        let placeholder = CoachReport(
            id: reportId, type: .weekly,
            periodStart: weekStart, periodEnd: weekEnd,
            report: nil, createdAt: now
        )
        coachReports.append(placeholder)

        Task {
            generatingCoachReportId = reportId
            failedCoachReportIds.remove(reportId)
            defer { generatingCoachReportId = nil }
            var payload: [String: Any] = [
                "type": "weekly",
                "period_start": weekStart.timeIntervalSince1970 * 1000,
                "period_end":   weekEnd.timeIntervalSince1970 * 1000,
                "created_at":   now.timeIntervalSince1970 * 1000,
                "status": "pending",
                "request_data": data
            ]
            payload["week_start_label"] = fmt.string(from: weekStart)
            payload["week_end_label"]   = fmt.string(from: weekEnd)
            do {
                try await FirebaseManager.shared.requestCoachReport(reportId: reportId, data: payload)
                let report = await pollCoachReport(id: reportId)
                if let report, let idx = coachReports.firstIndex(where: { $0.id == reportId }) {
                    coachReports[idx].report = report
                    DataStore.shared.saveCoachReports(coachReports)
                    let label = payload["week_start_label"] as? String ?? "this week"
                    scheduleCoachReportNotification(type: .weekly, periodLabel: label)
                } else {
                    failedCoachReportIds.insert(reportId)
                }
            } catch {
                reportErrorMessage = friendlyAuthError(error)
                failedCoachReportIds.insert(reportId)
            }
        }
    }

    private func generateMonthlyReport(year: Int? = nil, month: Int? = nil) {
        guard userProfile.aiReportsEnabled == true else { return }
        guard currentUserId != nil else { return }
        let cal = Calendar(identifier: .iso8601)
        let now = Date()
        guard let prevMonth = cal.date(byAdding: .month, value: -1, to: now) else { return }
        let y = year  ?? cal.component(.year,  from: prevMonth)
        let m = month ?? cal.component(.month, from: prevMonth)
        let reportId = "monthly-\(y)-\(String(format: "%02d", m))"

        guard !coachReports.contains(where: { $0.id == reportId }) else { return }

        let comps = DateComponents(year: y, month: m, day: 1)
        guard let monthStart = cal.date(from: comps),
              let monthEnd   = cal.date(byAdding: .month, value: 1, to: monthStart) else { return }

        let data = buildMonthlyData(from: monthStart, to: monthEnd)
        guard !data.isEmpty else { return }

        let placeholder = CoachReport(
            id: reportId, type: .monthly,
            periodStart: monthStart, periodEnd: monthEnd,
            report: nil, createdAt: now
        )
        coachReports.append(placeholder)

        Task {
            generatingCoachReportId = reportId
            failedCoachReportIds.remove(reportId)
            defer { generatingCoachReportId = nil }
            let payload: [String: Any] = [
                "type": "monthly",
                "period_start": monthStart.timeIntervalSince1970 * 1000,
                "period_end":   monthEnd.timeIntervalSince1970 * 1000,
                "created_at":   now.timeIntervalSince1970 * 1000,
                "status": "pending",
                "request_data": data
            ]
            do {
                try await FirebaseManager.shared.requestCoachReport(reportId: reportId, data: payload)
                let report = await pollCoachReport(id: reportId)
                if let report, let idx = coachReports.firstIndex(where: { $0.id == reportId }) {
                    coachReports[idx].report = report
                    DataStore.shared.saveCoachReports(coachReports)
                    let fmt = AppDates.formatter("MMMM yyyy")
                    let label = fmt.string(from: monthStart)
                    scheduleCoachReportNotification(type: .monthly, periodLabel: label)
                } else {
                    failedCoachReportIds.insert(reportId)
                }
            } catch {
                reportErrorMessage = friendlyAuthError(error)
                failedCoachReportIds.insert(reportId)
            }
        }
    }

    func generateComparisonReport(eventA: NightEvent, eventB: NightEvent) {
        guard userProfile.aiReportsEnabled == true else {
            reportErrorMessage = "Enable AI reports in Settings to share your night data with Anthropic."
            return
        }
        guard currentUserId != nil else { return }
        let now = Date()
        let reportId = "comparison-\(eventA.id)-\(eventB.id)"

        if coachReports.contains(where: { $0.id == reportId }) { return }

        let aData = buildEventSummaryData(event: eventA)
        let bData = buildEventSummaryData(event: eventB)
        guard !aData.isEmpty, !bData.isEmpty else { return }

        let currentYear = Calendar.current.component(.year, from: now)
        var userData: [String: Any] = [
            "userSex": userProfile.sex.rawValue,
            "userWeightKg": userProfile.weightKg,
        ]
        if let birthYear = userProfile.birthYear { userData["userAge"] = currentYear - birthYear }

        let placeholder = CoachReport(
            id: reportId, type: .comparison,
            periodStart: min(eventA.startTime, eventB.startTime),
            periodEnd: max(eventA.endTime ?? eventA.startTime, eventB.endTime ?? eventB.startTime),
            report: nil, createdAt: now,
            eventAId: eventA.id, eventBId: eventB.id
        )
        coachReports.append(placeholder)

        Task {
            generatingCoachReportId = reportId
            failedCoachReportIds.remove(reportId)
            defer { generatingCoachReportId = nil }
            var requestData = userData
            requestData["eventA"] = aData
            requestData["eventB"] = bData
            let payload: [String: Any] = [
                "type": "comparison",
                "period_start": placeholder.periodStart.timeIntervalSince1970 * 1000,
                "period_end":   placeholder.periodEnd.timeIntervalSince1970 * 1000,
                "created_at":   now.timeIntervalSince1970 * 1000,
                "event_a_id": eventA.id,
                "event_b_id": eventB.id,
                "status": "pending",
                "request_data": requestData
            ]
            do {
                try await FirebaseManager.shared.requestCoachReport(reportId: reportId, data: payload)
                let report = await pollCoachReport(id: reportId)
                if let report, let idx = coachReports.firstIndex(where: { $0.id == reportId }) {
                    coachReports[idx].report = report
                    DataStore.shared.saveCoachReports(coachReports)
                } else {
                    failedCoachReportIds.insert(reportId)
                }
            } catch {
                reportErrorMessage = friendlyAuthError(error)
                failedCoachReportIds.insert(reportId)
            }
        }
    }

    func retryNightReport(eventId: String) {
        failedReportEventIds.remove(eventId)
        generateAiReport(for: eventId)
    }

    func retryRecoveryBrief(eventId: String) {
        guard generatingRecoveryForEventId != eventId else { return }
        nightRecoveries.removeAll { $0.id == eventId && $0.report == nil }
        failedRecoveryEventIds.remove(eventId)
        generateRecoveryBrief(for: eventId)
    }

    func retryCoachReport(id: String) {
        guard let report = coachReports.first(where: { $0.id == id }) else { return }
        coachReports.removeAll { $0.id == id }
        failedCoachReportIds.remove(id)
        switch report.type {
        case .weekly:
            generateWeeklyReport(for: report.periodStart)
        case .monthly:
            let cal = Calendar(identifier: .iso8601)
            let y = cal.component(.year,  from: report.periodStart)
            let m = cal.component(.month, from: report.periodStart)
            generateMonthlyReport(year: y, month: m)
        case .comparison:
            guard let aId = report.eventAId, let bId = report.eventBId,
                  let eventA = events.first(where: { $0.id == aId }),
                  let eventB = events.first(where: { $0.id == bId }) else { return }
            generateComparisonReport(eventA: eventA, eventB: eventB)
        }
    }

    private func pollCoachReport(id: String) async -> String? {
        for _ in 0..<15 {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if let report = await FirebaseManager.shared.fetchCoachReport(reportId: id) {
                return report
            }
        }
        #if DEBUG
        print("❌ Coach report timeout: \(id)")
        #endif
        return nil
    }

    private func buildWeeklyData(from weekStart: Date, to weekEnd: Date) -> [String: Any] {
        let cal = Calendar(identifier: .iso8601)
        let now = Date()
        let weekNights = events.filter {
            $0.endTime != nil && $0.userId == currentUserId
            && $0.startTime >= weekStart && $0.startTime < weekEnd
        }
        guard !weekNights.isEmpty else { return [:] }

        var totalCals = 0.0; var totalWater = 0
        var peakBac = 0.0; var peakBacNight = ""
        var bacValues: [Double] = []
        var highestAlcoholNight = ""; var highestAlcoholGrams = 0.0
        var drivingNights = 0; var drivingExceeded = 0
        var bestHydrationNight = ""; var bestHydrationCount = 0 // one WaterEntry == one logged glass
        var bestBACNight = ""; var bestBACValue = Double.infinity

        for event in weekNights {
            let evEntries = entries.filter { $0.eventId == event.id }
            let evWater   = waterEntries.filter { $0.eventId == event.id }
            let nightDose = ReportAlcoholDose(entries: evEntries, drinkTypes: allDrinkTypes)
            totalCals   += totalCalories(for: event.id)
            totalWater  += evWater.count

            let timeline = BACCalculator.bacTimeline(
                entries: evEntries,
                drinkTypes: allDrinkTypes,
                profile: userProfile,
                eventStart: event.startTime
            )
            let nightPeak = timeline.max(by: { $0.bac < $1.bac })?.bac ?? 0
            bacValues.append(nightPeak)
            if nightPeak > peakBac { peakBac = nightPeak; peakBacNight = event.displayName }

            if nightDose.grams > highestAlcoholGrams {
                highestAlcoholGrams = nightDose.grams
                highestAlcoholNight = event.displayName
            }

            if evWater.count > bestHydrationCount {
                bestHydrationCount = evWater.count
                bestHydrationNight = event.displayName
            }
            if nightPeak > 0 && nightPeak < bestBACValue {
                bestBACValue = nightPeak
                bestBACNight = event.displayName
            }

            if event.drivingMode {
                drivingNights += 1
                if nightPeak > (event.bacLimit ?? 0.08) { drivingExceeded += 1 }
            }
        }

        let bestBehaviorType: String
        let bestBehaviorNight: String
        let bestBehaviorDetail: String
        if bestHydrationCount >= 2 {
            bestBehaviorType = "hydration"
            bestBehaviorNight = bestHydrationNight
            bestBehaviorDetail = "\(bestHydrationCount) glasses of water"
        } else if !bestBACNight.isEmpty {
            bestBehaviorType = "pace"
            bestBehaviorNight = bestBACNight
            bestBehaviorDetail = String(format: "%.3f peak BAC", bestBACValue)
        } else {
            bestBehaviorType = "none"
            bestBehaviorNight = ""
            bestBehaviorDetail = ""
        }

        let avgBac = bacValues.isEmpty ? 0.0 : bacValues.reduce(0, +) / Double(bacValues.count)
        let dateFmt = AppDates.formatter("MMM d")
        let currentYear = cal.component(.year, from: now)

        let weekEntries = weekNights.flatMap { event in entries.filter { $0.eventId == event.id } }
        let dose = ReportAlcoholDose(entries: weekEntries, drinkTypes: allDrinkTypes)

        var d: [String: Any] = [
            "userSex": userProfile.sex.rawValue,
            "userWeightKg": userProfile.weightKg,
            "weekStart": dateFmt.string(from: weekStart),
            "weekEnd":   dateFmt.string(from: cal.date(byAdding: .day, value: -1, to: weekEnd) ?? weekEnd),
            "nightCount": weekNights.count,
            "peakBac": peakBac,
            "peakBacNight": peakBacNight,
            "avgBacPerNight": avgBac,
            "totalWater": totalWater,
            "highestAlcoholNight": highestAlcoholNight,
            "bestBehaviorType": bestBehaviorType,
            "bestBehaviorNight": bestBehaviorNight,
            "bestBehaviorDetail": bestBehaviorDetail,
            "drivingNights": drivingNights,
            "drivingExceededBACLimit": drivingExceeded,
        ]
        if showsCalories { d["totalCalories"] = totalCals }
        d.merge(dose.fields()) { _, new in new }
        if let birthYear = userProfile.birthYear { d["userAge"] = currentYear - birthYear }
        if let h = userProfile.heightCm {
            d["userHeightCm"] = h
            d["userBMI"] = String(format: "%.1f", userProfile.weightKg / ((h / 100) * (h / 100)))
        }
        return d
    }

    private func buildMonthlyData(from monthStart: Date, to monthEnd: Date) -> [String: Any] {
        let cal = Calendar.current
        let monthNights = events.filter {
            $0.endTime != nil && $0.userId == currentUserId
            && $0.startTime >= monthStart && $0.startTime < monthEnd
        }
        guard !monthNights.isEmpty else { return [:] }

        var totalCals = 0.0; var totalWater = 0
        var peakBac = 0.0; var peakBacNight = ""
        var bacValues: [Double] = []
        var nightDates = Set<Date>()
        var drivingNights = 0; var drivingExceeded = 0
        var bestMonthBACNight = ""; var bestMonthBACValue = Double.infinity
        var frontLoadedNights = 0; var lateDrinkNights = 0; var mixingNights = 0

        for event in monthNights {
            let evEntries = entries.filter { $0.eventId == event.id }
            let evWater   = waterEntries.filter { $0.eventId == event.id }
            let nightDose = ReportAlcoholDose(entries: evEntries, drinkTypes: allDrinkTypes)
            totalCals   += totalCalories(for: event.id)
            totalWater  += evWater.count
            nightDates.insert(cal.startOfDay(for: event.startTime))

            let timeline = BACCalculator.bacTimeline(
                entries: evEntries,
                drinkTypes: allDrinkTypes,
                profile: userProfile,
                eventStart: event.startTime
            )
            let nightPeak = timeline.max(by: { $0.bac < $1.bac })?.bac ?? 0
            bacValues.append(nightPeak)
            if nightPeak > peakBac { peakBac = nightPeak; peakBacNight = event.displayName }

            // Best night (lowest non-zero peak BAC)
            if nightPeak > 0 && nightPeak < bestMonthBACValue {
                bestMonthBACValue = nightPeak
                bestMonthBACNight = event.displayName
            }

            // Front-loading measures alcohol mass in the first half of the night.
            if let evEnd = event.endTime {
                let duration = evEnd.timeIntervalSince(event.startTime)
                if duration > 0 {
                    let midPoint = event.startTime.addingTimeInterval(duration / 2)
                    if nightDose.grams > 0, nightDose.missingServings == 0,
                       nightDose.grams(upTo: midPoint) / nightDose.grams > 0.6 {
                        frontLoadedNights += 1
                    }
                }
            }

            // Late drinker detection (last drink between midnight and 5am)
            if let lastEntry = evEntries.max(by: { $0.timestamp < $1.timestamp }) {
                let hour = Calendar.current.component(.hour, from: lastEntry.timestamp)
                if hour < 5 { lateDrinkNights += 1 }
            }

            // Mixing detection (beer/wine AND spirits/agave in same night)
            var hasBeerWine = false; var hasSpirits = false
            for entry in evEntries {
                if let dt = allDrinkTypes.first(where: { $0.id == entry.drinkTypeId }) {
                    let cat = dt.drinkCategory
                    if cat == "beer" || cat == "wine" { hasBeerWine = true }
                    if cat == "spirits" || cat == "agave" { hasSpirits = true }
                }
            }
            if hasBeerWine && hasSpirits { mixingNights += 1 }

            if event.drivingMode {
                drivingNights += 1
                if nightPeak > (event.bacLimit ?? 0.08) { drivingExceeded += 1 }
            }
        }

        let nightCountM = monthNights.count
        let signatureMove: String
        if frontLoadedNights > nightCountM / 2 { signatureMove = "front_loads" }
        else if lateDrinkNights > nightCountM / 2 { signatureMove = "late_drinker" }
        else if mixingNights > nightCountM / 2 { signatureMove = "mixes_drinks" }
        else { signatureMove = "none" }

        let daysInMonth = cal.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let soberDays = daysInMonth - nightDates.count
        let avgBac = bacValues.isEmpty ? 0.0 : bacValues.reduce(0, +) / Double(bacValues.count)

        var weekBreakdowns: [[String: Any]] = []
        var weekStart = monthStart
        while weekStart < monthEnd {
            let weekEnd = min(cal.date(byAdding: .day, value: 7, to: weekStart) ?? monthEnd, monthEnd)
            let wNights = monthNights.filter { $0.startTime >= weekStart && $0.startTime < weekEnd }
            let wEntries = wNights.flatMap { night in entries.filter { $0.eventId == night.id } }
            let weekDose = ReportAlcoholDose(entries: wEntries, drinkTypes: allDrinkTypes)
            let wPeakBac = wNights.reduce(0.0) { (acc, event) -> Double in
                let evEntries = entries.filter { $0.eventId == event.id }
                let timeline = BACCalculator.bacTimeline(
                    entries: evEntries, drinkTypes: allDrinkTypes,
                    profile: userProfile, eventStart: event.startTime
                )
                return max(acc, timeline.max(by: { $0.bac < $1.bac })?.bac ?? 0)
            }
            weekBreakdowns.append(["nights": wNights.count, "standardDrinks": weekDose.standardDrinks,
                                   "missingServings": weekDose.missingServings, "peakBac": wPeakBac])
            weekStart = weekEnd
        }

        let prevMonthStart = cal.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart
        let prevMonthNightCount = events.filter {
            $0.endTime != nil && $0.userId == currentUserId
            && $0.startTime >= prevMonthStart && $0.startTime < monthStart
        }.count

        let monthFmt = AppDates.formatter("MMMM")
        let yearFmt  = DateFormatter(); yearFmt.dateFormat  = "yyyy"
        let currentYear = cal.component(.year, from: Date())

        let monthEntries = monthNights.flatMap { event in entries.filter { $0.eventId == event.id } }
        let dose = ReportAlcoholDose(entries: monthEntries, drinkTypes: allDrinkTypes)

        var d: [String: Any] = [
            "userSex": userProfile.sex.rawValue,
            "userWeightKg": userProfile.weightKg,
            "monthName": monthFmt.string(from: monthStart),
            "year": yearFmt.string(from: monthStart),
            "nightCount": monthNights.count,
            "peakBac": peakBac,
            "peakBacNight": peakBacNight,
            "avgBacPerNight": avgBac,
            "totalWater": totalWater,
            "soberDays": soberDays,
            "prevMonthNightCount": prevMonthNightCount,
            "weekBreakdowns": weekBreakdowns,
            "signatureMove": signatureMove,
            "bestMonthNight": bestMonthBACNight,
            "drivingNights": drivingNights,
            "drivingExceededBACLimit": drivingExceeded,
        ]
        if showsCalories { d["totalCalories"] = totalCals }
        d.merge(dose.fields()) { _, new in new }
        if let birthYear = userProfile.birthYear { d["userAge"] = currentYear - birthYear }
        if let h = userProfile.heightCm {
            d["userHeightCm"] = h
            d["userBMI"] = String(format: "%.1f", userProfile.weightKg / ((h / 100) * (h / 100)))
        }
        return d
    }

    private func buildEventSummaryData(event: NightEvent) -> [String: Any] {
        guard let endTime = event.endTime else { return [:] }
        let evEntries = entries.filter { $0.eventId == event.id }
        guard !evEntries.isEmpty else { return [:] }
        let evWater = waterEntries.filter { $0.eventId == event.id }
        let dose = ReportAlcoholDose(entries: evEntries, drinkTypes: allDrinkTypes)

        let timeline = BACCalculator.bacTimeline(
            entries: evEntries, drinkTypes: allDrinkTypes,
            profile: userProfile, eventStart: event.startTime
        )
        let peakPoint  = timeline.max(by: { $0.bac < $1.bac })
        let peakBAC    = peakPoint?.bac ?? 0
        let peakBacTime: String = {
            guard let date = peakPoint?.date else { return "" }
            let f = DateFormatter(); f.timeStyle = .short
            return f.string(from: date)
        }()
        let durationMinutes = Int(event.duration / 60)
        let cals = totalCalories(for: event.id)

        var result: [String: Any] = [
            "name": event.displayName,
            "durationMinutes": durationMinutes,
            "peakBac": peakBAC,
            "peakBacTime": peakBacTime,
            "waterMl": evWater.reduce(0) { $0 + $1.volumeMl },
        ]
        if showsCalories { result["totalCalories"] = cals }
        result.merge(dose.fields(start: event.startTime, end: endTime)) { _, new in new }
        if event.drivingMode {
            result["drivingMode"] = true
            result["drivedAboveLimit"] = peakBAC > (event.bacLimit ?? 0.08)
        }
        return result
    }

    func deleteCoachReport(id: String) {
        coachReports.removeAll { $0.id == id }
        DataStore.shared.saveCoachReports(coachReports)
        push { try await FirebaseManager.shared.deleteCoachReport(reportId: id) }
    }

    func cancelCoachReport(id: String) {
        coachReports.removeAll { $0.id == id }
        DataStore.shared.saveCoachReports(coachReports)
        if generatingCoachReportId == id { generatingCoachReportId = nil }
    }

    func updateEventNotes(id: String, notes: String) {
        updateEvent(id: id) { $0.notes = notes }
    }

    func deleteEvent(_ id: String) {
        let wasShared = sharedNightEvent()?.id == id
        let deleted = events.first { $0.id == id }
        DataStore.shared.deleteEvent(id)
        events.removeAll { $0.id == id }
        entries.removeAll { $0.eventId == id }
        waterEntries.removeAll { $0.eventId == id }
        foodEntries.removeAll { $0.eventId == id }
        if morningPlans.removeValue(forKey: id) != nil { DataStore.shared.saveMorningPlans(morningPlans) }
        if nightRecoveries.contains(where: { $0.id == id }) {
            nightRecoveries.removeAll { $0.id == id }
            DataStore.shared.saveNightRecoveries(nightRecoveries)
        }
        cancelMorningNotification(eventId: id)
        refreshWaterReminder()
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
        guard let idx = events.firstIndex(where: { $0.id == id }) else { return }
        mutate(&events[idx])
        DataStore.shared.updateEvent(events[idx])
        let updated = events[idx]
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
        let entry = DrinkEntry(
            id: generateId(),
            eventId: eventId,
            drinkTypeId: drinkTypeId,
            timestamp: Date(),
            quantity: quantity,
            comment: comment,
            volumeOverrideMl: volumeOverride,
            abvOverride: abvOverride,
            servingSizeLabel: servingSizeLabel
        )
        DataStore.shared.addEntry(entry)
        entries.append(entry)
        Haptics.shared.play(.pourEnd)
        scheduleUndo(entry)
        checkWarnings(after: entry, eventId: eventId)
        // Before the lock screen updates, so its camera button says "Add photo" with it.
        nudgePhoto(afterDrinkOn: eventId)
        // Move the shared clock to now, so the new drink's card starts from its
        // own timestamp instead of a tick that predates it.
        bacTick = Date()
        updateLiveActivity(for: eventId)
        push { try await FirebaseManager.shared.pushEntry(entry) }
        WatchBridge.shared.pushState()
        syncSharedNight()
        refreshIdleReminder()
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
        updateLiveActivity(for: eventId)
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
            self.updateLiveActivity(for: nudge.eventId)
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
        DataStore.shared.updateEntry(entry)
        if let idx = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[idx] = entry
        }
        push { try await FirebaseManager.shared.pushEntry(entry) }
        entriesChanged(on: entry.eventId)
    }

    /// Puts a removed drink back as it was: no new-drink buzz, toast or warnings.
    func restoreEntry(_ entry: DrinkEntry) {
        guard events.contains(where: { $0.id == entry.eventId }),
              !entries.contains(where: { $0.id == entry.id }) else { return }
        DataStore.shared.addEntry(entry)
        entries.append(entry)
        push { try await FirebaseManager.shared.pushEntry(entry) }
        entriesChanged(on: entry.eventId)
    }

    /// A drink already in the night changed: the lock screen, watch and friends follow.
    private func entriesChanged(on eventId: String) {
        if activeEvent?.id == eventId {
            // Warnings on screen were worked out with the old drink.
            activeWarnings = []
            bacTick = Date()
            updateLiveActivity(for: eventId)
        }
        WatchBridge.shared.pushState()
        syncSharedNight()
        refreshIdleReminder()
    }

    func deleteEntry(_ id: String) {
        // Judged while the drink is still in `entries`: the latch rule compares the
        // night with and without it.
        let releasesLatch = ceilingLatchReleases(removingEntry: id)
        DataStore.shared.deleteEntry(id)
        entries.removeAll { $0.id == id }
        push { try await FirebaseManager.shared.deleteEntry(id) }
        // A removed drink must not leave its undo toast up, or the toast's Undo
        // would act on an entry that is already gone.
        if undoEntry?.id == id {
            undoTask?.cancel()
            undoTask = nil
            undoEntry = nil
        }
        // Warnings on screen were computed with the drink in the night.
        activeWarnings = []
        // Undoing a drink changes the curve, so the lock screen and the push
        // server need the new one; before this they kept counting the drink.
        if let active = activeEvent {
            if releasesLatch { releaseCeilingLatch(eventId: active.id) }
            bacTick = Date()
            updateLiveActivity(for: active.id)
        }
        WatchBridge.shared.pushState()
        syncSharedNight()
        refreshIdleReminder()
    }

    /// What removing this drink does to BAC now and to the peak ahead, for the
    /// confirmation before removing it. Nil once the drink or its night is gone.
    func removalImpact(ofEntry id: String, now: Date = .now) -> BACRemovalImpact? {
        guard let entry = entries.first(where: { $0.id == id }),
              let event = events.first(where: { $0.id == entry.eventId }) else { return nil }
        return BACCalculator.removalImpact(
            removing: id,
            entries: entries.filter { $0.eventId == event.id },
            drinkTypes: allDrinkTypes,
            profile: userProfile,
            eventStart: event.startTime,
            stomachState: event.stomachState ?? .empty,
            stomachStateTimestamp: event.stomachStateTimestamp ?? event.startTime,
            foodEntries: foodEntries.filter { $0.eventId == event.id },
            asOf: now
        )
    }

    /// True when the drink belongs to the active night, that night's ceiling
    /// haptic has played, and without the drink the night never reached the
    /// ceiling: the buzz was the mistake's alone.
    private func ceilingLatchReleases(removingEntry id: String) -> Bool {
        guard let active = activeEvent,
              entries.contains(where: { $0.id == id && $0.eventId == active.id }),
              hasFiredCeilingCrossing(eventId: active.id),
              let impact = removalImpact(ofEntry: id) else { return false }
        return HapticSpec.releasesCeilingLatch(peakSoFar: impact.peakSoFarAfter, ceiling: Self.ceiling(for: active))
    }

    /// Clears the night's ceiling latch on disk and restarts the refresh task,
    /// whose in-memory copy of the latch is read once when the task starts.
    private func releaseCeilingLatch(eventId: String) {
        var fired = DataStore.shared.loadCeilingCrossedEventIds()
        fired.remove(eventId)
        DataStore.shared.saveCeilingCrossedEventIds(fired)
        if bacTimerTask != nil { startBACRefreshTimer(for: eventId) }
    }

    func undoLastEntry() {
        undoTask?.cancel()
        undoTask = nil
        if let e = undoEntry {
            deleteEntry(e.id)
            undoEntry = nil
            Haptics.shared.play(.light)
        }
    }

    private func scheduleUndo(_ entry: DrinkEntry) {
        undoTask?.cancel()
        undoEntry = entry
        undoTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            undoEntry = nil
        }
    }

    // MARK: - Water

    func refreshWaterReminder() {
        // With the files unread there is no running night in memory, and this would
        // cancel the real night's reminders.
        guard localDataReady else { return }
        // Every change that moves the water reminder can move the idle question too.
        refreshIdleReminder()
        guard let event = activeEvent else {
            WaterReminderManager.shared.cancel()
            return
        }
        let lastWater = waterEntries.filter { $0.eventId == event.id }.max { $0.timestamp < $1.timestamp }
        WaterReminderManager.shared.schedule(
            eventId: event.id,
            intervalMinutes: userProfile.waterReminderIntervalMinutes,
            lastWaterEntryId: lastWater?.id
        )
    }

    // MARK: - Idle nights

    private func idleSince(_ event: NightEvent) -> Date {
        let logs = entries.filter { $0.eventId == event.id }.map(\.timestamp)
            + waterEntries.filter { $0.eventId == event.id }.map(\.timestamp)
            + foodEntries.filter { $0.eventId == event.id }.map(\.timestamp)
        // createdAt too: a night just entered with an earlier start isn't idle yet.
        return IdleNight.lastActivity(started: max(event.startTime, event.createdAt), logs: logs,
                                      answered: IdleNight.answered(eventId: event.id))
    }

    /// What the server last heard of the running night's activity, so a refresh with
    /// nothing new sends nothing.
    private var reportedActivity: (eventId: String, at: Date)?

    /// Tells the server when the running night was last active (`touchNight`), so it can
    /// end the night after 7 quiet hours even when this phone never opens the app again.
    /// Every drink, glass of water, food and "I'm still out" passes through here.
    private func reportNightActivity(_ event: NightEvent) {
        guard currentUserId != nil else { return }
        let last = idleSince(event)
        if let reported = reportedActivity, reported.eventId == event.id, reported.at == last { return }
        let eventId = event.id
        reportedActivity = (eventId, last)
        Task { try? await FirebaseManager.shared.touchNight(eventId, lastActivity: last) }
    }

    /// Queues "Still out?" for 2 hours after the last activity of the running night.
    private func refreshIdleReminder() {
        let center = UNUserNotificationCenter.current()
        guard let event = activeEvent else {
            center.removePendingNotificationRequests(withIdentifiers: [IdleNight.notificationId])
            center.removeDeliveredNotifications(withIdentifiers: [IdleNight.notificationId])
            return
        }
        reportNightActivity(event)
        // Past its time the question has been asked; leave it where it is.
        guard let delay = IdleNight.askDelay(lastActivity: idleSince(event), now: Date()) else { return }
        center.removeDeliveredNotifications(withIdentifiers: [IdleNight.notificationId])
        center.add(IdleNight.notificationRequest(eventId: event.id, delay: delay))
    }

    /// Ends the running night once it has gone unanswered. Only after a cloud pull, so a
    /// drink logged or an end made on another device is seen first.
    private func endIdleNight(cloudEvents: [NightEvent], idleEnded: Set<String> = []) {
        guard let event = activeEvent else { return }
        if let end = cloudEvents.first(where: { $0.id == event.id })?.endTime {
            // The server ends a night after 7 quiet hours (`endIdleNights`): say so the
            // way this phone's own idle end does, not "ended on another device".
            endEvent(event.id, at: end, how: Self.cloudEndHow(endedIdle: idleEnded.contains(event.id)))
            return
        }
        let last = idleSince(event)
        guard IdleNight.isOver(lastActivity: last, now: Date()) else { return }
        endEvent(event.id, at: IdleNight.endTime(lastActivity: last), how: .quiet)
    }

    private func answerIdleNight(eventId: String, answer: IdleNight.Answer) {
        guard activeEvent?.id == eventId else { return }
        switch answer {
        case .end:
            endEvent(eventId)
        case .stillOut, .open:
            IdleNight.recordAnswer(eventId: eventId, at: Date())
            refreshIdleReminder()
            if answer == .open { pendingEventRoute = .event(eventId) }
        }
    }

    func addWater(eventId: String, volumeMl: Double = 250) {
        let entry = WaterEntry(id: generateId(), eventId: eventId, timestamp: Date(), volumeMl: volumeMl)
        DataStore.shared.addWaterEntry(entry)
        waterEntries.append(entry)
        Haptics.shared.play(.light)
        scheduleUndoWater(entry)
        if activeEvent?.id == eventId {
            refreshWaterReminder()
            updateLiveActivity(for: eventId)
        }
    }

    func undoLastWaterEntry() {
        undoWaterTask?.cancel()
        undoWaterTask = nil
        if let e = undoWaterEntry {
            deleteWaterEntry(e.id)
            undoWaterEntry = nil
            Haptics.shared.play(.light)
        }
    }

    private func scheduleUndoWater(_ entry: WaterEntry) {
        undoWaterTask?.cancel()
        undoWaterEntry = entry
        undoWaterTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            undoWaterEntry = nil
        }
    }

    func deleteWaterEntry(_ id: String) {
        DataStore.shared.deleteWaterEntry(id)
        waterEntries.removeAll { $0.id == id }
        // Its "added" toast goes with it.
        if undoWaterEntry?.id == id {
            undoWaterTask?.cancel()
            undoWaterTask = nil
            undoWaterEntry = nil
        }
        refreshWaterReminder()
        if let active = activeEvent { updateLiveActivity(for: active.id) }
    }

    func restoreWaterEntry(_ entry: WaterEntry) {
        guard events.contains(where: { $0.id == entry.eventId }),
              !waterEntries.contains(where: { $0.id == entry.id }) else { return }
        DataStore.shared.addWaterEntry(entry)
        waterEntries.append(entry)
        refreshWaterReminder()
        if activeEvent?.id == entry.eventId { updateLiveActivity(for: entry.eventId) }
    }

    // MARK: - Food

    func addFoodEntry(eventId: String, type: StomachState) {
        let entry = FoodEntry(id: generateId(), eventId: eventId, type: type, timestamp: Date())
        DataStore.shared.addFoodEntry(entry)
        foodEntries.append(entry)
        syncSharedNight()
        refreshIdleReminder()
    }

    func deleteFoodEntry(_ id: String) {
        DataStore.shared.deleteFoodEntry(id)
        foodEntries.removeAll { $0.id == id }
        syncSharedNight()
    }

    func restoreFoodEntry(_ entry: FoodEntry) {
        guard events.contains(where: { $0.id == entry.eventId }),
              !foodEntries.contains(where: { $0.id == entry.id }) else { return }
        DataStore.shared.addFoodEntry(entry)
        foodEntries.append(entry)
        syncSharedNight()
        refreshIdleReminder()
    }

    func foodList(for eventId: String) -> [FoodEntry] {
        foodEntries.filter { $0.eventId == eventId }
    }

    // MARK: - Drink Types

    func saveDrinkType(_ type: DrinkType) {
        var types = customDrinkTypes
        if let idx = types.firstIndex(where: { $0.id == type.id }) {
            types[idx] = type
        } else {
            types.append(type)
        }
        customDrinkTypes = types
        DataStore.shared.saveCustomDrinkTypes(types)
        push { try await FirebaseManager.shared.pushDrinkType(type) }
    }

    func deleteDrinkType(_ id: String) {
        customDrinkTypes.removeAll { $0.id == id }
        DataStore.shared.saveCustomDrinkTypes(customDrinkTypes)
        push { try await FirebaseManager.shared.deleteDrinkType(id) }
    }

    // MARK: - Profile

    /// `explicitShareStats`: only the stats switch passes true, so its "on" reaches the
    /// account (`pushProfile` sends an on only then; an off always goes).
    func updateUserProfile(_ profile: UserProfile, explicitShareStats: Bool = false) {
        userProfile = profile
        DataStore.shared.saveUserProfile(profile)
        // Pushed after the write, not before it: prepare() re-reads the profile from
        // disk, so a push made before the write could be overwritten with the old value.
        // Insurance for a future async save. Today it cannot race: DataStore.save is a
        // synchronous atomic write and AppState and Haptics share the main actor.
        Haptics.shared.setEnabled(profile.hapticsEnabled)
        push { try await FirebaseManager.shared.pushProfile(profile, explicitShareStats: explicitShareStats) }
        refreshWaterReminder()
    }

    /// Where each quick pick last showed, for one night (`QuickPicks.steady`). Not published:
    /// only the order of the next answer depends on it.
    private var quickPickPlaces: (eventId: String, ids: [String]) = ("", [])

    /// The night's quick picks: the night screen's buttons, the picker's QUICK PICKS row and
    /// the lock-screen buttons all come from here. Which drinks: `QuickPicks.ids`, the latest
    /// logged first. Where: each keeps its place while it stays (`QuickPicks.steady`).
    func quickPicks(for eventId: String, among drinkTypes: [DrinkType]) -> [DrinkType] {
        let picks = QuickPicks.ids(
            logged: entries.filter { $0.eventId == eventId }.map { (drinkTypeId: $0.drinkTypeId, timestamp: $0.timestamp) },
            favoriteIds: userProfile.favoriteDrinkIds,
            lockScreenIds: userProfile.liveActivityDrinkIds,
            catalogIds: drinkTypes.map(\.id)
        )
        let previous = quickPickPlaces.eventId == eventId ? quickPickPlaces.ids : []
        let ids = QuickPicks.steady(previous: previous, picks: picks)
        quickPickPlaces = (eventId, ids)
        let byId = Dictionary(drinkTypes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byId[$0] }
    }

    func isFavorite(_ drinkId: String) -> Bool {
        userProfile.favoriteDrinkIds.contains(drinkId)
    }

    func toggleFavoriteDrink(id: String) {
        if userProfile.favoriteDrinkIds.contains(id) {
            userProfile.favoriteDrinkIds.removeAll { $0 == id }
        } else {
            userProfile.favoriteDrinkIds.append(id)
        }
        updateUserProfile(userProfile)
    }

    // MARK: - Country detection
    //
    // Detection runs on every cold start (post-onboarding). The location is
    // taken once, reverse-geocoded, then discarded. The sheet only surfaces
    // when the detected country differs from BOTH the stored country and the
    // last country the user explicitly dismissed — so travellers get prompted
    // each time they cross a border, but repeat sessions in the same place
    // don't nag.

    var shouldAttemptCountryDetection: Bool {
        let p = userProfile
        guard p.onboardingComplete else { return false }
        guard currentUserId != nil else { return false }
        if p.countryDetectionDisabled { return false }
        return true
    }

    // Whether to actually present the sheet for this detection result. Hides
    // when detected == stored country, or detected == last-dismissed country.
    func shouldPromptForDetectedCountry(_ code: String) -> Bool {
        let p = userProfile
        if p.countryDetectionDisabled { return false }
        if code == p.countryCode { return false }
        if let dismissed = p.countryDetectionLastDismissedCode, code == dismissed {
            return false
        }
        return true
    }

    func applyDetectedCountry(_ country: LegalBACLimit) {
        var p = userProfile
        p.countryCode = country.countryCode
        p.bacLimit = country.limit(for: p.driverType)
        p.countryDetectionLastDismissedCode = nil
        updateUserProfile(p)
    }

    // User tapped "Keep mine" / "Got it" — remember the detected country so
    // we don't re-prompt for the same one. Next time the detector reports a
    // *different* country, the sheet shows again.
    func dismissDetectedCountry(_ code: String) {
        var p = userProfile
        p.countryDetectionLastDismissedCode = code
        updateUserProfile(p)
    }

    func disableCountryDetection() {
        var p = userProfile
        p.countryDetectionDisabled = true
        updateUserProfile(p)
    }

    // MARK: - Challenges

    func addChallenge(_ challenge: Challenge) {
        challenges.append(challenge)
        DataStore.shared.saveChallenges(challenges)
        push { try await FirebaseManager.shared.pushChallenge(challenge) }
    }

    func updateChallenge(_ challenge: Challenge) {
        if let idx = challenges.firstIndex(where: { $0.id == challenge.id }) {
            challenges[idx] = challenge
        }
        DataStore.shared.saveChallenges(challenges)
        push { try await FirebaseManager.shared.pushChallenge(challenge) }
    }

    func deleteChallenge(_ id: String) {
        challenges.removeAll { $0.id == id }
        DataStore.shared.saveChallenges(challenges)
        push { try await FirebaseManager.shared.deleteChallenge(id) }
    }

    // MARK: - Warnings

    private func checkWarnings(after entry: DrinkEntry, eventId: String) {
        guard userProfile.notifications.enabled else { return }
        guard let event = events.first(where: { $0.id == eventId }) else { return }

        let eventEntries = entries.filter { $0.eventId == eventId }
        let eventWater   = waterEntries.filter { $0.eventId == eventId }
        let bac = BACCalculator.currentBAC(
            entries: eventEntries,
            waterEntries: eventWater,
            drinkTypes: allDrinkTypes,
            profile: userProfile,
            eventStart: event.startTime
        )
        let prevEntries = eventEntries.dropLast()
        let prevBAC = BACCalculator.currentBAC(
            entries: Array(prevEntries),
            waterEntries: eventWater,
            drinkTypes: allDrinkTypes,
            profile: userProfile,
            eventStart: event.startTime
        )

        let calories = eventEntries.reduce(0.0) { sum, e in
            let dt = allDrinkTypes.first { $0.id == e.drinkTypeId }
            let vol = e.volumeOverrideMl ?? dt?.defaultVolumeMl ?? 0
            return sum + (dt?.calories(volumeMl: vol, quantity: e.quantity) ?? 0)
        }

        let ctx = WarningContext(
            currentBAC: bac,
            previousBAC: prevBAC,
            drivingMode: event.drivingMode,
            bacLimit: event.bacLimit ?? userProfile.resolvedBACLimit,
            drinksLastHour: BACCalculator.drinksInLastHour(entries: eventEntries),
            totalCalories: calories,
            showsCalories: showsCalories,
            previousStage: IntoxicationStage.stage(for: prevBAC),
            currentStage: IntoxicationStage.stage(for: bac),
            prefs: userProfile.notifications,
            eliminationRate: BACCalculator.eliminationRate(profile: userProfile)
        )
        let warnings = buildWarnings(context: ctx)
        if !warnings.isEmpty {
            activeWarnings = warnings
        }

        let hydration = BACCalculator.hydrationLevel(
            waterEntries: eventWater,
            drinkCount: eventEntries.reduce(0) { $0 + $1.quantity }
        )
        if hydration == .behind && userProfile.waterSuggestions {
            showWaterNudge = true
        }
    }

    func dismissWarnings() { activeWarnings = [] }
    func dismissWaterNudge() { showWaterNudge = false }

    // MARK: - Subscription sync

    func syncSubscriptionFromStore() {
        guard store.entitlementResolved else { return }
        var profile = userProfile
        let wasPro = profile.isPro
        profile.subscriptionTier = store.isPro ? .pro : .free
        profile.subscriptionPeriod = store.activePeriod
        if !store.isPro {
            profile.subscriptionStartedAt = nil
            cancelPendingRecoveryNotifications()
            // A lapsed subscriber with no free plans left can't open a plan, so
            // a morning notification queued while Pro must not invite them to.
            if freeMorningPlansLeft == 0 { cancelMorningNotifications() }
        } else if !wasPro {
            profile.subscriptionStartedAt = Date()
        }
        updateUserProfile(profile)
    }

    /// Clears recovery alerts already sitting in iOS's queue for a non-Pro account.
    /// Gating the request stops new ones, but a build that shipped without the gate
    /// leaves 8am alerts queued that would open straight onto the paywall — and a
    /// lapsed subscriber should stop being woken for briefs they can no longer read.
    private func cancelPendingRecoveryNotifications() {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier)
                .filter { $0.hasPrefix("siptrack.recovery-") }
            guard !ids.isEmpty else { return }
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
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
        let localEventIds = Set(events.map { $0.id })
        let newEvents = data.events.filter { !localEventIds.contains($0.id) }
        // Events already here keep the local copy, except incognito: if another
        // device turned it on, this one must stop sharing that night too.
        let cloudIncognito = Dictionary(
            data.events.map { ($0.id, $0.incognito) }, uniquingKeysWith: { first, _ in first }
        )
        var mergedEvents = events
        var incognitoChanged = false
        for i in mergedEvents.indices {
            guard let cloud = cloudIncognito[mergedEvents[i].id] else { continue }
            let merged = Self.mergedIncognito(local: mergedEvents[i].incognito, cloud: cloud)
            if merged != mergedEvents[i].incognito {
                mergedEvents[i].incognito = merged
                incognitoChanged = true
            }
        }
        if incognitoChanged || !newEvents.isEmpty {
            events = mergedEvents + newEvents
            DataStore.shared.saveEvents(events)
        }

        let localEntryIds = Set(entries.map { $0.id })
        let newEntries = data.entries.filter { !localEntryIds.contains($0.id) }
        if !newEntries.isEmpty {
            entries.append(contentsOf: newEntries)
            DataStore.shared.saveEntries(entries)
        }

        // Full replace: presets first so user-specific entries override them in mergedWith
        let cloudTypes = data.drinkTypes.sorted { $0.isPreset && !$1.isPreset }
        if !cloudTypes.isEmpty {
            customDrinkTypes = cloudTypes
            DataStore.shared.saveCustomDrinkTypes(customDrinkTypes)
        }

        let localChallengeIds = Set(challenges.map { $0.id })
        let newChallenges = data.challenges.filter { !localChallengeIds.contains($0.id) }
        if !newChallenges.isEmpty {
            challenges.append(contentsOf: newChallenges)
            DataStore.shared.saveChallenges(challenges)
        }

        let sharedStatsBefore = userProfile.shareStatsWithFriends
        if let cloud = data.profile {
            // Never downgrade onboardingComplete — the local write may not have
            // reached Firebase yet when this pull was issued.
            //
            // hapticsEnabled is rescued for a different reason: it is a
            // device-local preference that is neither pushed to nor pulled from
            // Firestore, so `cloud` always carries the default (on). Without this
            // every pull would silently switch haptics back on.
            //
            // photoPostsNoticeSeen only ever goes false → true, like onboardingComplete:
            // a pull that raced "Got it" (or a doc the rules haven't let it reach yet)
            // must not bring the notice back.
            var merged = cloud
            if userProfile.onboardingComplete { merged.onboardingComplete = true }
            if userProfile.photoPostsNoticeSeen { merged.photoPostsNoticeSeen = true }
            merged.hapticsEnabled = userProfile.hapticsEnabled
            // The same: kept on this phone only.
            merged.showCalories = userProfile.showCalories
            updateUserProfile(merged)
        } else if data.profileMissing {
            // Only when the server says the account has no profile yet. A read that
            // failed (offline right after a restart, say) proves nothing, and pushing
            // then would merge this phone's values over the account's real ones.
            push { try await FirebaseManager.shared.pushProfile(self.userProfile) }
        }
        // The switch changed on another phone: the doc follows it here too, once the
        // publish below runs.
        if userProfile.shareStatsWithFriends != sharedStatsBefore { profileStatsHeld = true }

        let localCoachIds = Set(coachReports.map { $0.id })
        let newCoach = data.coachReports.filter { !localCoachIds.contains($0.id) }
        if !newCoach.isEmpty {
            coachReports.append(contentsOf: newCoach)
            DataStore.shared.saveCoachReports(coachReports)
        }
        for cloud in data.coachReports {
            if let report = cloud.report,
               let idx = coachReports.firstIndex(where: { $0.id == cloud.id }),
               coachReports[idx].report == nil {
                coachReports[idx].report = report
                DataStore.shared.saveCoachReports(coachReports)
            }
        }
        refreshWaterReminder()
        // Releases any shared-night write held back until now, and deletes the shared
        // night if the merge just made it incognito. A failed or cache-only pull keeps writes
        // held (deletes still go out); refreshOnForeground/retrySync try again.
        if data.succeeded { hasAppliedCloudData = true }
        syncSharedNight()
        if data.succeeded { endIdleNight(cloudEvents: data.events, idleEnded: data.idleEndedIds) }
        // A night another phone just made incognito comes out of the stats too.
        if incognitoChanged { profileStatsHeld = true }
        // A stats publish held for this merge (sign-in, launch, a stale foreground, or a
        // night ended before it) goes now. A failed pull keeps it held.
        if profileStatsHeld { publishProfileStats() }
    }

    // MARK: - BAC helpers (for active event view)

    /// BAC that would result from logging `drinkTypeId` right now into `eventId`.
    func projectedBAC(forEventId eventId: String, addingDrinkTypeId dtId: String,
                      volumeOverrideMl: Double? = nil) -> Double {
        guard let event = events.first(where: { $0.id == eventId }) else { return 0 }
        let existing    = entries.filter { $0.eventId == eventId }
        let eventWater  = waterEntries.filter { $0.eventId == eventId }
        let eventFood   = foodEntries.filter { $0.eventId == eventId }
        let hypothetical = DrinkEntry(
            id: "__projected__",
            eventId: eventId,
            drinkTypeId: dtId,
            timestamp: Date(),
            quantity: 1,
            comment: nil,
            volumeOverrideMl: volumeOverrideMl,
            abvOverride: nil
        )
        return BACCalculator.currentBAC(
            entries: existing + [hypothetical],
            waterEntries: eventWater,
            drinkTypes: allDrinkTypes,
            profile: userProfile,
            eventStart: event.startTime,
            stomachState: event.stomachState ?? .empty,
            stomachStateTimestamp: event.stomachStateTimestamp ?? event.startTime,
            foodEntries: eventFood
        )
    }

    /// Peak BAC still ahead tonight, optionally with one more drink logged now.
    /// Used to warn before a drink rather than after the BAC has already risen.
    func projectedPeakBAC(forEventId eventId: String, addingDrinkTypeId dtId: String? = nil,
                          volumeOverrideMl: Double? = nil, now: Date = .now) -> Double {
        guard let event = events.first(where: { $0.id == eventId }) else { return 0 }
        var eventEntries = entries.filter { $0.eventId == eventId }
        if let dtId {
            eventEntries.append(DrinkEntry(
                id: "__projected__", eventId: eventId, drinkTypeId: dtId, timestamp: now,
                quantity: 1, comment: nil, volumeOverrideMl: volumeOverrideMl, abvOverride: nil
            ))
        }
        let eventFood = foodEntries.filter { $0.eventId == eventId }
        let stomach = event.stomachState ?? .empty
        let stomachAt = event.stomachStateTimestamp ?? event.startTime
        let points = BACCalculator.bacTimeline(
            entries: eventEntries, drinkTypes: allDrinkTypes, profile: userProfile,
            eventStart: event.startTime, stomachState: stomach,
            stomachStateTimestamp: stomachAt, foodEntries: eventFood
        )
        let nowBAC = BACCalculator.currentBAC(
            entries: eventEntries, waterEntries: [], drinkTypes: allDrinkTypes, profile: userProfile,
            eventStart: event.startTime, stomachState: stomach, stomachStateTimestamp: stomachAt,
            foodEntries: eventFood, asOf: now
        )
        return BACCalculator.futurePeakBAC(points, from: now, currentBAC: nowBAC)
    }

    func currentBAC(for eventId: String) -> Double {
        guard let event = events.first(where: { $0.id == eventId }) else { return 0 }
        let eventEntries = entries.filter { $0.eventId == eventId }
        let eventWater   = waterEntries.filter { $0.eventId == eventId }
        let eventFood    = foodEntries.filter { $0.eventId == eventId }
        return BACCalculator.currentBAC(
            entries: eventEntries,
            waterEntries: eventWater,
            drinkTypes: allDrinkTypes,
            profile: userProfile,
            eventStart: event.startTime,
            stomachState: event.stomachState ?? .empty,
            stomachStateTimestamp: event.stomachStateTimestamp ?? event.startTime,
            foodEntries: eventFood
        )
    }

    func totalDrinks(for eventId: String) -> Int {
        entries.filter { $0.eventId == eventId }.reduce(0) { $0 + $1.quantity }
    }

    /// The night's estimated peak BAC, worked out as the calendar does.
    func peakBAC(for event: NightEvent) -> Double {
        BACCalculator.estimatePeakBAC(
            entries: entries.filter { $0.eventId == event.id },
            drinkTypes: allDrinkTypes,
            weightKg: userProfile.weightKg,
            sex: userProfile.sex,
            eventStart: event.startTime,
            r: BACCalculator.profileR(profile: userProfile),
            beta: BACCalculator.eliminationRate(profile: userProfile)
        )
    }

    /// Off hides everything about calories (Settings).
    var showsCalories: Bool { userProfile.showCalories }

    /// A report's text as it is shown: without its calories once they are turned off.
    func shownReport(_ text: String) -> String {
        showsCalories ? text : CalorieText.removed(from: text)
    }

    func totalCalories(for eventId: String) -> Double {
        entries.filter { $0.eventId == eventId }.reduce(0.0) { sum, e in
            let dt = allDrinkTypes.first { $0.id == e.drinkTypeId }
            let vol = e.volumeOverrideMl ?? dt?.defaultVolumeMl ?? 0
            return sum + (dt?.calories(volumeMl: vol, quantity: e.quantity) ?? 0)
        }
    }
}
