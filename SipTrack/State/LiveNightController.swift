import Foundation
import SipTrackActivityKit

/// What runs while a night is live: the 10 s tick every live BAC is drawn on, the Live
/// Activity, the ceiling haptic, the warnings after a drink, the water reminder and the
/// quiet-night question. It reads the nights from `NightStore` and reaches the clock, the
/// lock screen and the reminders through a `LiveNightSystem`.
///
/// In `State/` with `AppState`, not in `Services/`: like `AppState` it decides what happens
/// across several stores and system services, while a service is one thin door to one of
/// them. `AppState` tells it when a night starts, ends or changes, and runs everything else
/// a change does (the cloud, the Watch, friends).
@MainActor
@Observable
final class LiveNightController {
    /// Moves every 10 s while a night runs, and to now after a log. Every view that shows a
    /// live BAC reads it, so they all recompute on the same clock. The screenshots set it.
    var bacTick: Date
    /// The warnings the last drink raised, until they are dismissed or the drinks change.
    var activeWarnings: [DrinkWarning] = []
    /// "Have some water", raised by a drink that left the night behind on water.
    var showWaterNudge = false

    /// False while the phone's files are still unread (`AppState.localDataReady`): with no
    /// running night in memory yet, a refresh would cancel the real night's reminders.
    @ObservationIgnored var isReady: () -> Bool = { true }
    /// Until when the lock screen's camera says "Add photo" for the night, if it does.
    @ObservationIgnored var photoNudgeUntil: (NightEvent) -> Date? = { _ in nil }

    @ObservationIgnored private let nights: NightStore
    @ObservationIgnored private let system: any LiveNightSystem
    @ObservationIgnored private var tick: Task<Void, Never>?
    /// What the night's curve depends on. The curve is rebuilt and re-sent to the push
    /// server only when this changes, not on every 10 s tick.
    @ObservationIgnored private var lockScreenCurveKey: String?
    /// What the server last heard of the running night's activity, so a refresh with
    /// nothing new sends nothing.
    @ObservationIgnored private var reportedActivity: (eventId: String, at: Date)?
    /// Where each quick pick last showed, for one night (`QuickPicks.steady`). Only the
    /// order of the next answer depends on it.
    @ObservationIgnored private var quickPickPlaces: (eventId: String, ids: [String]) = ("", [])

    init(nights: NightStore, system: any LiveNightSystem) {
        self.nights = nights
        self.system = system
        bacTick = system.now
    }

    private var profile: UserProfile { nights.sources.profile() }
    private var drinkTypes: [DrinkType] { nights.sources.drinkTypes() }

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

    // MARK: - The night starts, resumes and ends

    /// A night was just started: the tick, the Live Activity and the reminders begin.
    func nightStarted(_ event: NightEvent) {
        startTick(for: event.id)
        lockScreenCurveKey = nil
        system.startLiveActivity(eventName: event.displayName, eventId: event.id,
                                 quickDrinks: lockScreenQuickDrinks(for: event.id))
        refreshWaterReminder()
    }

    /// The phone's files were read at launch: a night still running resumes its tick.
    func appLaunched() {
        refreshWaterReminder()
        if let active = nights.activeEvent { startTick(for: active.id) }
    }

    /// The running night ended: the tick, the Live Activity and its reminders stop.
    func nightEnded() {
        tick?.cancel()
        tick = nil
        system.endLiveActivity()
        refreshWaterReminder()
    }

    /// Re-reads the clock and pushes the lock screen at once. Called when the app
    /// comes back to the foreground: the 10 s tick is suspended in the background,
    /// so without this the screen showed the time it was left at until the next
    /// tick, and the lock screen kept the last value from before it was locked.
    func refreshLiveState() {
        guard isReady() else { return }
        bacTick = system.now
        if let active = nights.activeEvent {
            if tick == nil { startTick(for: active.id) }
            updateLiveActivity(for: active.id)
        }
    }

    /// Sign-out: the reminders of the account's night go with it.
    func reset() {
        system.cancelWaterReminder()
    }

    // MARK: - The tick

    private func startTick(for eventId: String) {
        tick?.cancel()
        tick = Task {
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
                await system.pause(for: .seconds(10))
                bacTick = system.now  // single clock: all views re-render here
                // A cancelled pause returns at once, so a cancelled task still reaches
                // this line once. Don't judge a night that was just ended.
                if !Task.isCancelled {
                    let bac = nights.currentBAC(for: eventId)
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
                    // Activity for a night `nightEnded` has just ended.
                    updateLiveActivity(for: eventId, bac: bac)
                }
            }
        }
    }

    // MARK: - After a log

    /// A log of the night changed: the shared clock moves to now, so a new drink's card
    /// starts from its own time instead of a tick that predates it, and the lock screen
    /// shows the change.
    func nightChanged(_ eventId: String) {
        bacTick = system.now
        updateLiveActivity(for: eventId)
    }

    /// Raises the warnings and the water nudge the drink just logged calls for.
    func checkWarnings(afterDrinkOn eventId: String) {
        let profile = profile
        guard profile.notifications.enabled, let log = nights.log(forEventId: eventId) else { return }
        let warnings = buildWarnings(context: NightStats.warningContext(
            afterLastDrinkIn: log, bacLimit: log.event.bacLimit ?? profile.resolvedBACLimit,
            showsCalories: profile.showCalories, drinkTypes: drinkTypes, profile: profile
        ))
        if !warnings.isEmpty { activeWarnings = warnings }
        if profile.waterSuggestions && NightStats.isBehindOnWater(log) { showWaterNudge = true }
    }

    func dismissWarnings() { activeWarnings = [] }
    func dismissWaterNudge() { showWaterNudge = false }

    // MARK: - The ceiling

    /// Whether this night's ceiling-crossed haptic has already played. The file is
    /// the source of truth, so a force-quit and relaunch keeps it latched and
    /// sign-out (which deletes the file) resets it with no extra step.
    ///
    /// A live tick does hold an in-memory copy: it reads this once when it starts
    /// and latches its own `alreadyFired` when it fires, rather than re-reading a
    /// settled fact every 10 s. That copy can only be stale in the safe direction —
    /// it is seeded from disk, it never un-latches on its own, and the task is
    /// recreated on every launch and every new event — so a wrong guess means one
    /// haptic too few, never one too many. The one un-latch is removing the drink
    /// whose buzz it was: `releaseCeilingLatch` clears the file and restarts the
    /// tick, so the copy is re-read.
    private func hasFiredCeilingCrossing(eventId: String) -> Bool {
        system.ceilingCrossedEventIds.contains(eventId)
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
    private func checkCeilingCrossing(eventId: String, from previousBAC: Double?, to bac: Double,
                                      alreadyFired: Bool) -> Bool {
        guard let event = nights.events.first(where: { $0.id == eventId }),
              let ceiling = Self.ceiling(for: event) else { return false }
        let fires = if let previousBAC {
            HapticSpec.crossingFires(previousBAC: previousBAC, currentBAC: bac, ceiling: ceiling,
                                     alreadyFired: alreadyFired)
        } else {
            HapticSpec.firstObservationFires(currentBAC: bac, ceiling: ceiling, alreadyFired: alreadyFired)
        }
        guard fires else { return false }

        system.playCeilingCrossed()
        // Local only: never on NightEvent, which syncs to Firestore.
        system.ceilingCrossedEventIds.insert(eventId)
        return true
    }

    /// True when the drink belongs to the active night, that night's ceiling
    /// haptic has played, and without the drink the night never reached the
    /// ceiling: the buzz was the mistake's alone. Asked while the drink is still
    /// in the night: the rule compares the night with and without it.
    func ceilingLatchReleases(removingEntry id: String) -> Bool {
        guard let active = nights.activeEvent,
              nights.entries.contains(where: { $0.id == id && $0.eventId == active.id }),
              hasFiredCeilingCrossing(eventId: active.id),
              let impact = nights.removalImpact(ofEntry: id) else { return false }
        return HapticSpec.releasesCeilingLatch(peakSoFar: impact.peakSoFarAfter, ceiling: Self.ceiling(for: active))
    }

    /// Clears the night's ceiling latch on disk and restarts the tick, whose
    /// in-memory copy of the latch is read once when the tick starts.
    func releaseCeilingLatch(eventId: String) {
        system.ceilingCrossedEventIds.remove(eventId)
        if tick != nil { startTick(for: eventId) }
    }

    // MARK: - The Live Activity

    /// The night's quick picks: the night screen's buttons, the picker's QUICK PICKS row and
    /// the lock-screen buttons all come from here. Which drinks: `QuickPicks.ids`, the latest
    /// logged first. Where: each keeps its place while it stays (`QuickPicks.steady`).
    func quickPicks(for eventId: String, among drinkTypes: [DrinkType]) -> [DrinkType] {
        let profile = profile
        let picks = QuickPicks.ids(
            logged: nights.drinks(on: eventId).map { (drinkTypeId: $0.drinkTypeId, timestamp: $0.timestamp) },
            favoriteIds: profile.favoriteDrinkIds,
            lockScreenIds: profile.liveActivityDrinkIds,
            catalogIds: drinkTypes.map(\.id)
        )
        let previous = quickPickPlaces.eventId == eventId ? quickPickPlaces.ids : []
        let ids = QuickPicks.steady(previous: previous, picks: picks)
        quickPickPlaces = (eventId, ids)
        let byId = Dictionary(drinkTypes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byId[$0] }
    }

    /// The lock-screen buttons: the same drinks, in the same order, as the
    /// picker's QUICK PICKS row. Re-sent on every update, so a logged drink, a new
    /// favourite or a Lock Screen Drinks change reaches the buttons.
    private func lockScreenQuickDrinks(for eventId: String) -> [SipTrackActivityAttributes.QuickDrink] {
        quickPicks(for: eventId, among: drinkTypes).map {
            SipTrackActivityAttributes.QuickDrink(id: $0.id, name: $0.name, symbol: $0.sfSymbol)
        }
    }

    /// Pushes the lock-screen state. `bac` is for a caller that has just computed
    /// this night's BAC and can hand it over — the 10 s tick needs it for the
    /// ceiling check anyway, and `currentBAC(for:)` is the full kinetics model plus
    /// three array filters, not worth running twice per tick. Omit it and this
    /// computes its own, which is what the one-off callers (an added drink) do.
    func updateLiveActivity(for eventId: String, bac: Double? = nil) {
        guard let event = nights.events.first(where: { $0.id == eventId }) else { return }
        let now = system.now
        let profile = profile
        let resolvedBAC = bac ?? nights.currentBAC(for: eventId)

        var safeToDriveAt: Date? = nil
        if event.drivingMode {
            let limit = BACCalculator.drivingThreshold(limit: event.bacLimit ?? profile.resolvedBACLimit)
            if resolvedBAC > limit {
                // Use the user's profile elimination rate so the lock-screen
                // countdown matches the in-app DriveWarningBanner exactly.
                let beta = BACCalculator.eliminationRate(profile: profile)
                let hoursUntilSafe = BACCalculator.hoursToReduceBAC(from: resolvedBAC, to: limit, beta: beta)
                safeToDriveAt = now.addingTimeInterval(hoursUntilSafe * 3600)
            }
        }

        let hoursToSober = BACCalculator.hoursToZeroBAC(resolvedBAC, profile: profile)
        let drinkCount = nights.totalDrinks(for: eventId)
        system.updateLiveActivity(LockScreenNight(
            bac: resolvedBAC,
            drinkCount: drinkCount,
            stage: IntoxicationStage.stage(for: resolvedBAC),
            elapsedMinutes: Int(max(0, now.timeIntervalSince(event.startTime)) / 60),
            safeToDriveAt: safeToDriveAt,
            soberAt: hoursToSober > 0 ? now.addingTimeInterval(hoursToSober * 3600) : nil,
            startedAt: event.startTime,
            hydrationBalance: nights.water(on: eventId).count - drinkCount,
            currentDrink: latestDrinkForLockScreen(eventId: eventId),
            quickDrinks: lockScreenQuickDrinks(for: eventId),
            photoNudgeUntil: photoNudgeUntil(event),
            pushSamples: lockScreenPushSamples(for: event, currentBAC: resolvedBAC)
        ))
    }

    private func latestDrinkForLockScreen(eventId: String) -> (name: String, symbol: String, startedAt: Date, minutes: Int)? {
        guard let entry = nights.drinks(on: eventId).max(by: { $0.timestamp < $1.timestamp }),
              let type = drinkTypes.first(where: { $0.id == entry.drinkTypeId })
        else { return nil }
        let minutes = type.drinkingMinutes(volumeMl: entry.volumeOverrideMl, quantity: entry.quantity)
        return (type.name, type.sfSymbol, entry.timestamp, max(1, Int(minutes.rounded())))
    }

    /// The projected curve for the push server, or nil when it has not changed
    /// since the last call. Values are what the lock screen shows: BAC plus the
    /// stage name and colour it falls in.
    private func lockScreenPushSamples(for event: NightEvent, currentBAC: Double) -> [[String: Any]]? {
        let log = nights.log(for: event)
        let profile = profile
        let key = [
            event.id,
            "\(log.entries.count)",
            "\(log.entries.reduce(0.0) { $0 + $1.timestamp.timeIntervalSince1970 + Double($1.quantity) + ($1.volumeOverrideMl ?? 0) })",
            "\(log.food.count)",
            String(describing: event.stomachState),
            "\(profile.weightKg)",
            "\(BACCalculator.profileR(profile: profile))",
        ].joined(separator: "|")
        guard key != lockScreenCurveKey else { return nil }
        lockScreenCurveKey = key
        let points = NightStats.timeline(log, drinkTypes: drinkTypes, profile: profile)
        return BACCalculator.lockScreenSchedule(points, from: system.now, currentBAC: currentBAC).map { point in
            let stage = IntoxicationStage.stage(for: point.bac)
            return [
                "t": point.date.timeIntervalSince1970,
                "b": (point.bac * 100_000).rounded() / 100_000,
                "s": stage.name,
                "c": stage.colorHex,
            ]
        }
    }

    // MARK: - Water

    /// Reminds of water on the running night's interval, counted from its last glass; with
    /// no night running, there is no reminder.
    func refreshWaterReminder() {
        guard isReady() else { return }
        // Every change that moves the water reminder can move the idle question too.
        refreshIdleReminder()
        guard let event = nights.activeEvent else {
            system.cancelWaterReminder()
            return
        }
        let lastWater = nights.water(on: event.id).max { $0.timestamp < $1.timestamp }
        system.scheduleWaterReminder(eventId: event.id, intervalMinutes: profile.waterReminderIntervalMinutes,
                                     lastWaterEntryId: lastWater?.id)
    }

    // MARK: - A quiet night

    /// A running night ended for going quiet: when, and how "Night over" tells it.
    struct IdleEnd: Equatable {
        let eventId: String
        let at: Date
        let how: NightEnding.How
    }

    private func idleSince(_ event: NightEvent) -> Date {
        // createdAt too: a night just entered with an earlier start isn't idle yet.
        IdleNight.lastActivity(started: max(event.startTime, event.createdAt), logs: nights.logTimes(on: event.id),
                               answered: system.stillOutAnswer(eventId: event.id))
    }

    /// Tells the server when the running night was last active (`touchNight`), so it can
    /// end the night after 7 quiet hours even when this phone never opens the app again.
    /// Every drink, glass of water, food and "I'm still out" passes through here.
    private func reportNightActivity(_ event: NightEvent) {
        guard nights.sources.uid() != nil else { return }
        let last = idleSince(event)
        if let reported = reportedActivity, reported.eventId == event.id, reported.at == last { return }
        reportedActivity = (event.id, last)
        system.touchNight(event.id, lastActivity: last)
    }

    /// Queues "Still out?" for 2 hours after the last activity of the running night.
    func refreshIdleReminder() {
        guard let event = nights.activeEvent else {
            system.withdrawStillOut()
            return
        }
        reportNightActivity(event)
        // Past its time the question has been asked; leave it where it is.
        guard let delay = IdleNight.askDelay(lastActivity: idleSince(event), now: system.now) else { return }
        system.askStillOut(eventId: event.id, after: delay)
    }

    /// How the running night ends for having gone unanswered, if it does: as the cloud
    /// ended it, or an hour after its last sign of life once it has been quiet too long.
    /// Asked only after a cloud pull, so a drink logged or an end made on another device
    /// is seen first.
    func idleEnd(cloudEvents: [NightEvent], idleEndedIds: Set<String>) -> IdleEnd? {
        guard let event = nights.activeEvent else { return nil }
        if let end = cloudEvents.first(where: { $0.id == event.id })?.endTime {
            // The server ends a night after 7 quiet hours (`endIdleNights`): say so the
            // way this phone's own idle end does, not "ended on another device".
            return .init(eventId: event.id, at: end, how: Self.cloudEndHow(endedIdle: idleEndedIds.contains(event.id)))
        }
        let last = idleSince(event)
        guard IdleNight.isOver(lastActivity: last, now: system.now) else { return nil }
        return .init(eventId: event.id, at: IdleNight.endTime(lastActivity: last), how: .quiet)
    }

    /// How a night that came back from the cloud already ended is announced: the server's
    /// idle end reads like this phone's own ("Nothing logged for 7 hours…").
    nonisolated static func cloudEndHow(endedIdle: Bool) -> NightEnding.How {
        endedIdle ? .quiet : .elsewhere
    }

    /// "I'm still out", or a tap on "Still out?": the running night's quiet clock starts
    /// again. Which screen that tap opens is the Router's business (`DeepLinkPlan`).
    func stillOut(eventId: String) {
        guard nights.activeEvent?.id == eventId else { return }
        system.recordStillOutAnswer(eventId: eventId, at: system.now)
        refreshIdleReminder()
    }
}
