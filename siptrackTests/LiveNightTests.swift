import Foundation
import SipTrackActivityKit
import Testing
@testable import siptrack

/// A `LiveNightSystem` that keeps everything in memory and whose clock moves only when the test
/// says so. The tick's pause waits until `tick()` (or a cancellation) wakes it.
@MainActor
final class FakeLiveNightSystem: LiveNightSystem {
    var now: Date
    private(set) var pauses: [Duration] = []
    private var sleepers: [UUID: CheckedContinuation<Void, Never>] = [:]
    private(set) var ceilingBuzzes = 0
    var ceilingCrossedEventIds: Set<String> = []
    private(set) var started: [(eventId: String, quickDrinks: [SipTrackActivityAttributes.QuickDrink])] = []
    private(set) var updates: [LockScreenNight] = []
    /// Set true to stand for iOS ending the card, or a person swiping it away.
    var liveActivityNeedsCard = false
    private(set) var endedLiveActivities = 0
    private(set) var waterSchedules: [(eventId: String, intervalMinutes: Int?, lastWaterEntryId: String?)] = []
    private(set) var waterCancels = 0
    private(set) var stillOutQuestions: [(eventId: String, delay: TimeInterval)] = []
    private(set) var stillOutWithdrawals = 0
    private var answers: [String: Date] = [:]
    private(set) var touches: [(eventId: String, lastActivity: Date)] = []

    init(now: Date) { self.now = now }

    func pause(for duration: Duration) async {
        pauses.append(duration)
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume() } else { sleepers[id] = continuation }
            }
        } onCancel: {
            Task { @MainActor in self.wake(id) }
        }
    }

    private func wake(_ id: UUID) { sleepers.removeValue(forKey: id)?.resume() }

    /// Lets a tick that has just started, or just ran, reach its next pause: the count of pauses
    /// passes `count`. Gives up after a hundred turns of the main actor, as a stopped tick never pauses.
    func waitForPause(after count: Int) async {
        for _ in 0..<100 where pauses.count <= count { await Task.yield() }
    }

    /// Moves the clock 10 seconds and runs one tick, back to its next pause.
    func tick() async {
        now = now.addingTimeInterval(10)
        let count = pauses.count
        sleepers.keys.forEach(wake)
        await waitForPause(after: count)
    }

    func playCeilingCrossed() { ceilingBuzzes += 1 }

    func startLiveActivity(eventName: String, eventId: String, quickDrinks: [SipTrackActivityAttributes.QuickDrink]) {
        started.append((eventId, quickDrinks))
    }

    func updateLiveActivity(_ night: LockScreenNight) { updates.append(night) }
    func endLiveActivity() { endedLiveActivities += 1 }

    func scheduleWaterReminder(eventId: String, intervalMinutes: Int?, lastWaterEntryId: String?) {
        waterSchedules.append((eventId, intervalMinutes, lastWaterEntryId))
    }

    func cancelWaterReminder() { waterCancels += 1 }
    func askStillOut(eventId: String, after delay: TimeInterval) { stillOutQuestions.append((eventId, delay)) }
    func withdrawStillOut() { stillOutWithdrawals += 1 }
    func stillOutAnswer(eventId: String) -> Date? { answers[eventId] }
    func recordStillOutAnswer(eventId: String, at date: Date) { answers[eventId] = date }
    func touchNight(_ eventId: String, lastActivity: Date) { touches.append((eventId, lastActivity)) }
}

/// What runs while a night is live, pinned with a clock the test moves: the 10 s tick, the
/// Live Activity, the ceiling haptic and its latch, the water reminder and the quiet night.
/// The BAC itself is read at the real time, from drinks the tests date from it.
///
/// Serialized: starting a night writes to the app's files, which each test cleans up.
@Suite(.serialized)
@MainActor
struct LiveNightTests {
    private let system = FakeLiveNightSystem(now: Date())
    /// This test's own files.
    private let storage = DataStore(directory: TestApp.folder())

    private static var profile: UserProfile {
        var p = UserProfile()
        p.weightKg = 80
        p.sex = .male
        p.birthYear = 1990
        p.waterReminderIntervalMinutes = 45
        return p
    }

    private func app() -> AppLifecycle {
        let state = TestApp(storage: storage, liveNight: system).state
        state.session.currentUserId = nil
        state.nightStore.events = []
        state.nightStore.entries = []
        state.nightStore.waterEntries = []
        state.nightStore.foodEntries = []
        state.drinkCatalog.customDrinkTypes = []
        state.profileStore.userProfile = Self.profile
        return state
    }

    /// A night started half an hour ago, its tick waiting for the clock.
    private func startNight(_ state: AppLifecycle, targetBAC: Double? = nil, drivingMode: Bool = false,
                            bacLimit: Double? = nil) async -> NightEvent {
        let pauses = system.pauses.count
        let night = state.nightOps.createEvent(name: nil, drivingMode: drivingMode, bacLimit: bacLimit,
                                               targetBAC: targetBAC, startTime: system.now.addingTimeInterval(-1800))
        await system.waitForPause(after: pauses)
        return night
    }

    /// Four beers logged 40 minutes ago: well over 0.02 now.
    private func heavyDrink(on eventId: String, id: String = UUID().uuidString) -> DrinkEntry {
        DrinkEntry(id: id, eventId: eventId, drinkTypeId: "beer", timestamp: Date().addingTimeInterval(-2400),
                   quantity: 4, comment: nil, volumeOverrideMl: nil, abvOverride: nil)
    }


    // MARK: - The tick

    @Test func theNightTicksEveryTenSecondsOnTheSharedClock() async {
        let state = app()
        _ = await startNight(state)
        #expect(system.pauses == [.seconds(10)])

        await system.tick()
        #expect(state.liveNight.bacTick == system.now)
        await system.tick()
        #expect(state.liveNight.bacTick == system.now)
        #expect(system.pauses == [.seconds(10), .seconds(10), .seconds(10)])
    }

    @Test func aLoggedDrinkAndAForegroundMoveTheClockToNow() async {
        let state = app()
        let night = await startNight(state)

        system.now = system.now.addingTimeInterval(3)
        state.nightOps.addDrink(eventId: night.id, drinkTypeId: "beer")
        #expect(state.liveNight.bacTick == system.now)

        system.now = system.now.addingTimeInterval(300)
        let updates = system.updates.count
        state.liveNight.refreshLiveState()
        #expect(state.liveNight.bacTick == system.now)
        #expect(system.updates.count == updates + 1)
    }

    @Test func endingTheNightStopsTheTickAndTheLockScreen() async {
        let state = app()
        let night = await startNight(state)
        let cancels = system.waterCancels

        state.nightOps.endEvent(night.id)
        let pauses = system.pauses.count
        await system.tick()

        #expect(system.pauses.count == pauses)
        #expect(system.endedLiveActivities == 1)
        #expect(system.waterCancels == cancels + 1)
    }

    // MARK: - The Live Activity

    @Test func theLockScreenStartsWithTheNightAndFollowsEveryTick() async throws {
        let state = app()
        let night = await startNight(state)
        #expect(system.started.map(\.eventId) == [night.id])
        #expect(system.started.first?.quickDrinks.map(\.id) == state.liveNight.quickPicks(for: night.id, among: state.drinkCatalog.allDrinkTypes).map(\.id))

        await system.tick()
        let first = try #require(system.updates.last)
        #expect(first.elapsedMinutes == 30)
        #expect(first.startedAt == night.startTime)
        #expect(first.drinkCount == 0)
        #expect(first.hydrationBalance == 0)
        #expect(first.bac == 0)
        #expect(first.soberAt == nil)
        #expect(first.safeToDriveAt == nil)
        #expect(first.pushSamples != nil)

        await system.tick()
        #expect(system.updates.last?.pushSamples == nil)

        state.nightOps.addDrink(eventId: night.id, drinkTypeId: "beer")
        let afterDrink = try #require(system.updates.last)
        #expect(afterDrink.drinkCount == 1)
        #expect(afterDrink.hydrationBalance == -1)
        #expect(afterDrink.currentDrink?.name == "Beer")
        #expect(afterDrink.pushSamples != nil)
    }

    @Test func aDriverSeesWhenTheyCanDriveAndWhenTheyAreSober() async throws {
        let state = app()
        let night = await startNight(state, drivingMode: true, bacLimit: 0.02)
        state.nightStore.entries = [heavyDrink(on: night.id)]

        await system.tick()

        let update = try #require(system.updates.last)
        let profile = Self.profile
        let limit = BACCalculator.drivingThreshold(limit: 0.02)
        #expect(update.bac > limit)
        #expect(update.stage.name == IntoxicationStage.stage(for: update.bac).name)
        // Read off the night's curve, so never earlier than the level now alone would say.
        let toDrive = state.nightStore.hoursToDrive(for: night.id, limit: 0.02, now: system.now)
        #expect(update.safeToDriveAt == system.now.addingTimeInterval(toDrive * 3600))
        #expect(toDrive >= BACCalculator.hoursToReduceBAC(from: update.bac, to: limit,
                                                         beta: BACCalculator.eliminationRate(profile: profile)) - 0.01)
        let toSober = state.nightStore.hoursToSober(for: night.id, now: system.now)
        #expect(update.soberAt == system.now.addingTimeInterval(toSober * 3600))
    }

    // MARK: - The ceiling

    @Test func theCeilingBuzzesOnceWhenTheNightFirstCrossesIt() async {
        let state = app()
        let night = await startNight(state, targetBAC: 0.02)
        let heavy = heavyDrink(on: night.id)

        await system.tick()
        #expect(system.ceilingBuzzes == 0)

        state.nightStore.entries = [heavy]
        await system.tick()
        #expect(system.ceilingBuzzes == 1)
        #expect(system.ceilingCrossedEventIds == [night.id])

        await system.tick()
        state.nightStore.entries = []
        await system.tick()
        state.nightStore.entries = [heavy]
        await system.tick()
        #expect(system.ceilingBuzzes == 1)
    }

    @Test func aNightFirstSeenAboveItsCeilingBuzzesOnlyIfItNeverHas() async {
        let state = app()
        let night = await startNight(state, targetBAC: 0.02)
        state.nightStore.entries = [heavyDrink(on: night.id)]
        await system.tick()
        #expect(system.ceilingBuzzes == 1)

        let pauses = system.pauses.count
        let resumed = state.nightOps.createEvent(name: nil, drivingMode: false, bacLimit: nil, targetBAC: 0.02,
                                        startTime: system.now.addingTimeInterval(-1800))
        // Read by the new tick when it starts: this night buzzed before a relaunch.
        system.ceilingCrossedEventIds.insert(resumed.id)
        state.nightStore.entries = [heavyDrink(on: resumed.id)]
        await system.waitForPause(after: pauses)
        await system.tick()
        #expect(system.ceilingBuzzes == 1)
    }

    @Test func theCeilingIsThePersonalOneElseTheDrivingLimitElseNone() async {
        let state = app()
        let byLimit = await startNight(state, bacLimit: 0.02)
        state.nightStore.entries = [heavyDrink(on: byLimit.id)]
        await system.tick()
        #expect(system.ceilingBuzzes == 1)

        let none = await startNight(state)
        state.nightStore.entries = [heavyDrink(on: none.id)]
        await system.tick()
        #expect(system.ceilingBuzzes == 1)
    }

    @Test func removingTheDrinkThatAloneCrossedTheCeilingReleasesIt() async {
        let state = app()
        let night = await startNight(state, targetBAC: 0.02)
        let mistake = heavyDrink(on: night.id, id: "live-night-mistake")
        state.nightStore.entries = [mistake]
        await system.tick()
        #expect(system.ceilingBuzzes == 1)

        let pauses = system.pauses.count
        state.nightOps.deleteEntry(mistake.id)
        await system.waitForPause(after: pauses)
        #expect(system.ceilingCrossedEventIds.isEmpty)
        #expect(system.pauses.count == pauses + 1)

        state.nightStore.entries = [heavyDrink(on: night.id)]
        await system.tick()
        #expect(system.ceilingBuzzes == 2)
    }

    @Test func removingADrinkKeepsTheLatchWhenTheNightCrossedWithoutIt() async {
        let state = app()
        let night = await startNight(state, targetBAC: 0.02)
        let extra = heavyDrink(on: night.id)
        state.nightStore.entries = [heavyDrink(on: night.id), extra]
        await system.tick()

        state.nightOps.deleteEntry(extra.id)

        #expect(system.ceilingCrossedEventIds == [night.id])
    }

    // MARK: - Water

    @Test func theWaterReminderFollowsTheRunningNightAndItsLastGlass() async throws {
        let state = app()
        let night = await startNight(state)
        #expect(system.waterSchedules.last?.eventId == night.id)
        #expect(system.waterSchedules.last?.intervalMinutes == 45)
        #expect(system.waterSchedules.last?.lastWaterEntryId == nil)

        state.nightOps.addWater(eventId: night.id)
        let glass = try #require(state.nightStore.waterEntries.first)
        #expect(system.waterSchedules.last?.lastWaterEntryId == glass.id)

        let cancels = system.waterCancels
        state.nightOps.endEvent(night.id)
        #expect(system.waterCancels == cancels + 1)
    }

    // MARK: - A quiet night

    @Test func stillOutIsAskedTwoHoursAfterTheLastSignOfLife() async throws {
        let state = app()
        let night = await startNight(state)
        let started = max(night.startTime, night.createdAt)
        let first = try #require(system.stillOutQuestions.last)
        #expect(first.eventId == night.id)
        #expect(abs(first.delay - (IdleNight.askAfter - system.now.timeIntervalSince(started))) < 0.001)

        system.now = system.now.addingTimeInterval(1800)
        state.liveNight.stillOut(eventId: night.id)
        #expect(abs((system.stillOutQuestions.last?.delay ?? 0) - IdleNight.askAfter) < 0.001)

        state.nightOps.endEvent(night.id)
        #expect(system.stillOutWithdrawals >= 1)
    }

    @Test func theServerHearsOfEachNewSignOfLifeOnce() async {
        let state = app()
        state.session.currentUserId = "live-night-tests"
        let night = await startNight(state)
        let touches = system.touches.count
        #expect(touches >= 1)
        #expect(system.touches.last?.eventId == night.id)

        state.liveNight.refreshWaterReminder()
        #expect(system.touches.count == touches)

        system.now = system.now.addingTimeInterval(60)
        state.liveNight.stillOut(eventId: night.id)
        #expect(system.touches.count == touches + 1)
        #expect(system.touches.last?.lastActivity == system.now)
    }

    @Test func aNightQuietForSevenHoursEndsAnHourAfterItsLastSignOfLife() async throws {
        let state = app()
        let night = await startNight(state)
        let last = max(night.startTime, night.createdAt)
        let pulled = FirebaseManager.PulledData(events: [], entries: [], drinkTypes: [], challenges: [],
                                                profile: nil, coachReports: [], succeeded: true)

        system.now = last.addingTimeInterval(IdleNight.endAfter - 1)
        state.cloudSync.apply(pulled)
        #expect(state.nightStore.activeEvent?.id == night.id)

        system.now = last.addingTimeInterval(IdleNight.endAfter)
        state.cloudSync.apply(pulled)
        let ended = try #require(state.nightStore.events.first { $0.id == night.id })
        #expect(ended.endTime == last.addingTimeInterval(IdleNight.tail))
        #expect(state.nightOps.nightEnding == NightEnding(eventId: night.id, how: .quiet))
    }

    @Test func aNightTheServerEndedEndsHereAtItsTime() async throws {
        let state = app()
        let night = await startNight(state)
        var cloud = night
        let end = system.now.addingTimeInterval(-60)
        cloud.endTime = end
        let pulled = FirebaseManager.PulledData(events: [cloud], entries: [], drinkTypes: [], challenges: [],
                                                profile: nil, coachReports: [], succeeded: true,
                                                idleEndedIds: [night.id])

        state.cloudSync.apply(pulled)

        #expect(state.nightStore.events.first { $0.id == night.id }?.endTime == end)
        #expect(state.nightOps.nightEnding == NightEnding(eventId: night.id, how: .quiet))
    }

    // MARK: - Starting and ending (`NightOperations`)

    @Test func anEndedNightWaitsForItsScreenUntilItIsClosedOrANewNightStarts() async throws {
        let saved = NightEnding.unseen()
        defer { NightEnding.saveUnseen(saved) }
        let state = app()
        let night = await startNight(state)
        #expect(state.nightOps.nightEnding == nil)

        state.nightOps.endEvent(night.id)
        let ending = NightEnding(eventId: night.id, how: .you)
        #expect(state.nightOps.nightEnding == ending)
        #expect(NightEnding.unseen() == ending)

        // On screen: the next launch doesn't play it again, but it stays until closed.
        state.nightOps.nightEndingPlayed()
        #expect(NightEnding.unseen() == nil)
        #expect(state.nightOps.nightEnding == ending)
        state.nightOps.nightEndingClosed()
        #expect(state.nightOps.nightEnding == nil)

        state.nightOps.endEvent(night.id)
        _ = await startNight(state)
        #expect(state.nightOps.nightEnding == nil)
        #expect(NightEnding.unseen() == nil)
    }

    @Test func aNewNightTakesTheProfilesIncognitoUnlessTheCallerChose() async throws {
        let state = app()
        state.profileStore.userProfile.incognitoByDefault = true
        let byDefault = state.nightOps.createEvent(name: nil, drivingMode: false, bacLimit: nil)
        #expect(byDefault.isIncognito)
        state.nightOps.endEvent(byDefault.id)

        let chosen = state.nightOps.createEvent(name: "Out", drivingMode: true, bacLimit: 0.05, targetBAC: 0.04,
                                                stomachState: .fullMeal, incognito: false)
        #expect(!chosen.isIncognito)
        let saved = try #require(state.nightStore.events.first { $0.id == chosen.id })
        #expect(saved.name == "Out" && saved.drivingMode && saved.bacLimit == 0.05 && saved.targetBAC == 0.04)
        #expect(saved.stomachState == .fullMeal && saved.stomachStateTimestamp == saved.startTime)
        // Whole seconds, as the phone stores it.
        #expect(saved.startTime.timeIntervalSince1970.rounded() == saved.startTime.timeIntervalSince1970)
        #expect(state.nightStore.activeEvent?.id == chosen.id)
        state.nightOps.endEvent(chosen.id)
        state.nightOps.nightEndingClosed()
    }

    @Test func aNightsNoteIsSavedOnTheNight() async throws {
        let state = app()
        let night = await startNight(state)
        state.nightOps.updateEventNotes(id: night.id, notes: "Great night")
        #expect(state.nightStore.events.first { $0.id == night.id }?.notes == "Great night")
        #expect(storage.loadEvents().first { $0.id == night.id }?.notes == "Great night")
    }

    /// iOS ends a Live Activity after eight hours, and a person can swipe it away. The
    /// night carries on with nothing on the lock screen until the next thing they log.
    @Test func aDrinkPutsBackTheCardIOSTookAway() async throws {
        let state = app()
        let night = await startNight(state)
        #expect(system.started.count == 1)

        system.liveActivityNeedsCard = true
        _ = state.nightOps.addDrink(eventId: night.id, drinkTypeId: "beer")

        #expect(system.started.count == 2)
        #expect(system.started.last?.eventId == night.id)
        // The card is new, so the server needs the curve again: its old one went with the
        // token that died.
        #expect(system.updates.last?.pushSamples != nil)
        // The card is back up: the next drink leaves it alone.
        system.liveActivityNeedsCard = false
        _ = state.nightOps.addDrink(eventId: night.id, drinkTypeId: "beer")
        #expect(system.started.count == 2)
    }

    /// Water is the thing the app nudges people to log: it brings the card back too.
    @Test func waterPutsBackTheCardIOSTookAway() async throws {
        let state = app()
        let night = await startNight(state)
        system.liveActivityNeedsCard = true

        state.nightOps.addWater(eventId: night.id)

        #expect(system.started.count == 2)
    }

    /// Opening the app is the one moment a card can always be put up again: iOS refuses to
    /// start one from the background, where a drink logged on the watch arrives.
    @Test func openingTheAppPutsBackTheCardIOSTookAway() async throws {
        let state = app()
        let night = await startNight(state)
        system.liveActivityNeedsCard = true

        state.liveNight.refreshLiveState()

        #expect(system.started.count == 2)
        #expect(system.started.last?.eventId == night.id)
    }

    @Test func aNightThatEndedGetsNoCardBack() async throws {
        let state = app()
        let night = await startNight(state)
        state.nightOps.endEvent(night.id)
        state.nightOps.nightEndingClosed()
        let startsBefore = system.started.count

        system.liveActivityNeedsCard = true
        state.liveNight.nightChanged(night.id)

        #expect(system.started.count == startsBefore)
    }
}
