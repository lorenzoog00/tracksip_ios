import Foundation
import Testing
@testable import siptrack

/// The level is the person's, not the night's: it falls with the clock, so a night that starts
/// while there is still alcohol in the blood begins with it instead of at zero. What it carries
/// over counts towards the BAC alone, never towards the night's drinks or its curve.
@MainActor
struct NightCarryOverTests {
    private let now = Date()
    private var profile: UserProfile {
        var p = UserProfile(); p.weightKg = 70; p.sex = .male; return p
    }

    private func night(_ id: String, user: String? = "yo", from: TimeInterval, to: TimeInterval? = nil,
                       driving: Bool = false) -> NightEvent {
        let start = now.addingTimeInterval(from)
        return NightEvent(id: id, userId: user, name: nil, startTime: start, endTime: to.map { now.addingTimeInterval($0) },
                          drivingMode: driving, bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
    }

    private func drink(_ id: String, on eventId: String, at: TimeInterval, quantity: Int = 1) -> DrinkEntry {
        DrinkEntry(id: id, eventId: eventId, drinkTypeId: "tequila", timestamp: now.addingTimeInterval(at),
                   quantity: quantity, comment: nil, volumeOverrideMl: nil, abvOverride: nil)
    }

    /// A store holding these nights and drinks, read with a 70 kg profile.
    private func store(_ events: [NightEvent], _ entries: [DrinkEntry], uid: String? = "yo") throws -> NightStore {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("carryover-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = NightStore(storage: DataStore(directory: folder))
        store.events = events
        store.entries = entries
        store.sources = NightSources(uid: { uid }, profile: { self.profile },
                                     drinkTypes: { DrinkType.presets })
        return store
    }

    @Test func aNightStartedWithAlcoholStillInTheBloodDoesNotBeginAtZero() throws {
        let over = night("vieja", from: -4 * 3600, to: -2 * 3600)
        let fresh = night("nueva", from: -60 * 60)
        let store = try store([over, fresh], [drink("d1", on: "vieja", at: -3 * 3600, quantity: 3)])

        #expect(store.currentBAC(for: "vieja") > 0)
        // The same blood, read twice: the new night starts at the level the old one left.
        #expect(abs(store.currentBAC(for: "nueva") - store.currentBAC(for: "vieja")) < 0.0005)
    }

    @Test func alcoholFromLongBeforeTheNightIsGone() throws {
        let over = night("vieja", from: -20 * 3600, to: -18 * 3600)
        let fresh = night("nueva", from: -60 * 60)
        let store = try store([over, fresh], [drink("d1", on: "vieja", at: -19 * 3600, quantity: 3)])

        #expect(store.currentBAC(for: "nueva") == 0)
    }

    @Test func anotherAccountsNightIsNotCarriedOver() throws {
        let over = night("vieja", user: "otro", from: -4 * 3600, to: -2 * 3600)
        let fresh = night("nueva", from: -60 * 60)
        let store = try store([over, fresh], [drink("d1", on: "vieja", at: -3 * 3600, quantity: 3)])

        #expect(store.currentBAC(for: "nueva") == 0)
    }

    @Test func whatIsCarriedOverIsNotCountedAsTheNightsOwn() throws {
        let over = night("vieja", from: -4 * 3600, to: -2 * 3600)
        let fresh = night("nueva", from: -60 * 60)
        let store = try store([over, fresh], [drink("d1", on: "vieja", at: -3 * 3600, quantity: 3)])

        #expect(store.totalDrinks(for: "nueva") == 0)
        #expect(store.totalCalories(for: "nueva") == 0)
        let log = try #require(store.log(forEventId: "nueva"))
        #expect(log.entries.isEmpty)
        #expect(log.carryOver.drinks.map(\.id) == ["d1"])
    }

    @Test func theNightBeforesPeakIsNotThisNightsPeak() throws {
        let over = night("vieja", from: -4 * 3600, to: -2 * 3600)
        let fresh = night("nueva", from: -60 * 60)
        let store = try store([over, fresh], [drink("d1", on: "vieja", at: -3 * 3600, quantity: 3)])

        let carried = store.peakBAC(for: fresh)
        #expect(carried > 0)
        #expect(carried < store.peakBAC(for: over))
        // Its curve is its own: it starts when the night did, not at the drink before it.
        let curve = NightStats.timeline(try #require(store.log(forEventId: "nueva")),
                                        drinkTypes: DrinkType.presets, profile: profile)
        #expect(curve.allSatisfy { $0.date >= fresh.startTime })
    }

    @Test func aDrinkOfTheNightRisesOverWhatItCarried() throws {
        let over = night("vieja", from: -4 * 3600, to: -2 * 3600)
        let fresh = night("nueva", from: -60 * 60)
        let carried = [drink("d1", on: "vieja", at: -3 * 3600, quantity: 3)]
        let store = try store([over, fresh], carried)
        let before = store.currentBAC(for: "nueva")

        store.entries = carried + [drink("d2", on: "nueva", at: -45 * 60)]

        #expect(store.currentBAC(for: "nueva") > before)
    }

    @Test func aNightThatCarriesNothingReadsExactlyAsBefore() throws {
        let fresh = night("sola", from: -2 * 3600)
        let entries = [drink("d1", on: "sola", at: -90 * 60)]
        let store = try store([fresh], entries)

        let onItsOwn = BACCalculator.currentBAC(
            entries: entries, waterEntries: [], drinkTypes: DrinkType.presets, profile: profile,
            eventStart: fresh.startTime, asOf: now
        )
        #expect(abs(store.currentBAC(for: "sola") - onItsOwn) < 0.0005)
        #expect(store.log(forEventId: "sola")?.carryOver.drinks.isEmpty == true)
    }

    /// The night's own food is what it declares; a meal eaten during the night before only
    /// slows the drinks that came after it.
    @Test func foodFromTheNightBeforeSlowsWhatItCarriesAndNotTheRest() {
        let over = night("vieja", from: -4 * 3600, to: -2 * 3600)
        let fresh = night("nueva", from: -60 * 60)
        let carried = drink("d1", on: "vieja", at: -3 * 3600, quantity: 3)
        let meal = FoodEntry(id: "f1", eventId: "vieja", type: .fullMeal, timestamp: now.addingTimeInterval(-3.5 * 3600))

        let withMeal = NightLog(fresh, from: [carried], food: [meal], previous: [over, fresh])
        let withoutMeal = NightLog(fresh, from: [carried], food: [], previous: [over, fresh])

        #expect(withMeal.carryOver.food.map(\.id) == ["f1"])
        #expect(withMeal.food.isEmpty)
        // Half an hour after that drink, the meal is still holding it in the stomach.
        let absorbing = now.addingTimeInterval(-2.5 * 3600)
        let fed = NightStats.currentBAC(withMeal, drinkTypes: DrinkType.presets, profile: profile, asOf: absorbing)
        let empty = NightStats.currentBAC(withoutMeal, drinkTypes: DrinkType.presets, profile: profile, asOf: absorbing)
        #expect(fed < empty)
    }

    // MARK: - The 12-hour window

    @Test func aDrinkJustInsideTheWindowIsCarried() throws {
        let over = night("vieja", from: -12.5 * 3600, to: -11 * 3600)
        let fresh = night("nueva", from: 0)
        let store = try store([over, fresh], [drink("d1", on: "vieja", at: -11.5 * 3600, quantity: 10)])

        #expect(store.currentBAC(for: "vieja") > 0.02)
        #expect(abs(store.currentBAC(for: "nueva") - store.currentBAC(for: "vieja")) < 0.0005)
    }

    @Test func theSameDrinkJustOutsideTheWindowIsNot() throws {
        let over = night("vieja", from: -13 * 3600, to: -12 * 3600)
        let fresh = night("nueva", from: 0)
        let store = try store([over, fresh], [drink("d1", on: "vieja", at: -12.5 * 3600, quantity: 10)])

        #expect(store.currentBAC(for: "vieja") > 0.02)
        #expect(store.currentBAC(for: "nueva") == 0)
    }

    // MARK: - What the numbers people act on do with it

    @Test func theCountdownToDriveCountsWhatTheNightCarries() throws {
        let over = night("vieja", from: -4 * 3600, to: -2 * 3600)
        let fresh = night("nueva", from: -60 * 60)
        let store = try store([over, fresh], [drink("d1", on: "vieja", at: -3 * 3600, quantity: 6)])

        #expect(store.currentBAC(for: "nueva") > 0.05)
        #expect(store.hoursToDrive(for: "nueva", limit: 0.05, now: now) > 0)
        #expect(store.hoursToSober(for: "nueva", now: now) > 0)
    }

    /// The crossing the warning watches for happened on the night before. Without this, a night
    /// that starts over the limit never shows "Do Not Drive" at all.
    @Test func aNightThatStartsOverTheLimitWarnsOnItsFirstDrink() throws {
        let over = night("vieja", from: -4 * 3600, to: -2 * 3600)
        let fresh = night("nueva", from: -30 * 60, driving: true)
        let store = try store([over, fresh], [drink("d1", on: "vieja", at: -3 * 3600, quantity: 6),
                                              drink("d2", on: "nueva", at: -5 * 60)])
        let log = try #require(store.log(forEventId: "nueva"))

        let warnings = buildWarnings(context: NightStats.warningContext(
            afterLastDrinkIn: log, bacLimit: 0.05, showsCalories: false,
            drinkTypes: DrinkType.presets, profile: profile
        ))

        #expect(warnings.contains { $0.kind == .bacExceeded })
    }

    /// The meter, the lock screen and the summary read one curve: signed out, the summary used
    /// to build its own without the carry-over and count hours to drive that did not exist.
    @Test func theSummaryReadsTheSameCurveAsTheMeterWhenSignedOut() throws {
        let over = night("vieja", user: nil, from: -4 * 3600, to: -2 * 3600)
        let fresh = night("nueva", user: nil, from: -60 * 60)
        let store = try store([over, fresh], [drink("d1", on: "vieja", at: -3 * 3600, quantity: 6)], uid: nil)

        let review = store.nightReview(for: fresh, now: now)

        #expect(review.log.carryOver.drinks.map(\.id) == ["d1"])
        #expect(abs((NightStats.peak(review.timeline)?.bac ?? 0) - store.peakBAC(for: fresh)) < 0.0005)
    }

    // MARK: - The stomach the night before declared

    @Test func theStomachTheNightBeforeDeclaredTravelsWithItsDrinks() throws {
        var fed = night("vieja", from: -4 * 3600, to: -2 * 3600)
        fed.stomachState = .fullMeal
        fed.stomachStateTimestamp = now.addingTimeInterval(-4 * 3600)
        let fresh = night("nueva", from: -60 * 60)
        let entries = [drink("d1", on: "vieja", at: -3 * 3600, quantity: 6)]

        let withMeal = try store([fed, fresh], entries)
        let fasting = try store([night("vieja", from: -4 * 3600, to: -2 * 3600), fresh], entries)

        // The same drinks, the same curve: the meal is not left behind with its night.
        #expect(abs(withMeal.currentBAC(for: "nueva") - withMeal.currentBAC(for: "vieja")) < 0.0005)
        #expect(withMeal.currentBAC(for: "nueva") < fasting.currentBAC(for: "nueva"))
    }

    /// The guard in `computeStomachFactor`: a state declared at the night's start never slowed
    /// a drink logged before it.
    @Test func aDrinkBackDatedBeforeTheStomachWasDeclaredIsNotSlowedByIt() {
        let drank = now.addingTimeInterval(-3 * 3600)
        let declaredLater = now.addingTimeInterval(-2 * 3600)
        let entry = drink("d1", on: "n", at: -3 * 3600, quantity: 6)
        func bac(_ state: StomachState) -> Double {
            BACCalculator.currentBAC(entries: [entry], waterEntries: [], drinkTypes: DrinkType.presets,
                                     profile: profile, eventStart: drank, stomachState: state,
                                     stomachStateTimestamp: declaredLater, asOf: now)
        }

        #expect(bac(.fullMeal) == bac(.empty))
    }

    // MARK: - Changes to what it carries

    @Test func removingTheDrinkItCarriedTakesTheLevelWithIt() throws {
        let over = night("vieja", from: -4 * 3600, to: -2 * 3600)
        let fresh = night("nueva", from: -60 * 60)
        let store = try store([over, fresh], [drink("d1", on: "vieja", at: -3 * 3600, quantity: 6)])
        #expect(store.currentBAC(for: "nueva") > 0)

        store.entries = []

        #expect(store.currentBAC(for: "nueva") == 0)
    }
}

/// The push server replays a schedule of BAC values while the phone sleeps. When what the
/// night carries changes — a drink synced from another phone, the night before deleted — the
/// schedule has to be sent again, or the lock screen counts down from a level that is gone.
@MainActor
struct NightCarryOverPushTests {
    private let system = FakeLiveNightSystem(now: Date())

    @Test func theServersScheduleIsSentAgainWhenWhatTheNightCarriesChanges() async {
        let app = TestApp(liveNight: system).state
        app.session.currentUserId = nil
        var profile = UserProfile(); profile.weightKg = 70; profile.sex = .male
        app.profileStore.userProfile = profile
        let earlier = system.now.addingTimeInterval(-3 * 3600)
        app.nightStore.events = [NightEvent(id: "antes", userId: nil, name: nil, startTime: earlier,
                                            endTime: system.now.addingTimeInterval(-3600), drivingMode: false,
                                            bacLimit: nil, notes: nil, aiReport: nil, createdAt: earlier)]
        let pauses = system.pauses.count
        let night = app.nightOps.createEvent(name: nil, drivingMode: false, bacLimit: nil,
                                             startTime: system.now.addingTimeInterval(-600))
        await system.waitForPause(after: pauses)

        // Nothing has changed since the night's first schedule: the server keeps the one it has.
        app.liveNight.nightChanged(night.id)
        app.liveNight.nightChanged(night.id)
        #expect(!system.updates.isEmpty)
        #expect(system.updates.last?.pushSamples == nil)

        // A drink on the night before, arriving from another phone, raises this night's level.
        app.nightStore.entries = [DrinkEntry(id: "d1", eventId: "antes", drinkTypeId: "tequila",
                                             timestamp: system.now.addingTimeInterval(-2 * 3600), quantity: 4,
                                             comment: nil, volumeOverrideMl: nil, abvOverride: nil)]
        app.liveNight.nightChanged(night.id)

        #expect(system.updates.last?.pushSamples != nil)
        #expect((system.updates.last?.bac ?? 0) > 0)
    }
}
