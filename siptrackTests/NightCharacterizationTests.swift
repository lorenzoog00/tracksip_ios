import Foundation
import Testing
@testable import siptrack

/// What the night does today, pinned before its data moved out of `AppState`: logging,
/// editing and removing a drink, water or food, the running night, its totals, the BAC with
/// the gulp rule, the check before a drink, and the files saved nights are read from.
///
/// Each test builds an `AppLifecycle`, puts its own nights and logs in memory (whatever this
/// simulator has stored) and removes what it saved to the app's files. Serialized: the tests
/// share those files with the host app.
@Suite(.serialized)
@MainActor
struct NightCharacterizationTests {
    private static let prefix = "nightchar-"

    private var beer: DrinkType { DrinkType.presets.first { $0.id == "beer" }! }

    private static var profile: UserProfile {
        var p = UserProfile()
        p.weightKg = 80
        p.sex = .male
        p.birthYear = 1990
        return p
    }

    private func newId() -> String { Self.prefix + UUID().uuidString }

    private func night(
        start: Date = Date().addingTimeInterval(-3600), end: Date? = nil, userId: String? = nil,
        drivingMode: Bool = false, bacLimit: Double? = nil, targetBAC: Double? = nil,
        stomach: StomachState? = nil, stomachAt: Date? = nil
    ) -> NightEvent {
        NightEvent(
            id: newId(), userId: userId, name: nil, startTime: start, endTime: end,
            drivingMode: drivingMode, bacLimit: bacLimit, targetBAC: targetBAC, notes: nil,
            aiReport: nil, createdAt: start, stomachState: stomach, stomachStateTimestamp: stomachAt
        )
    }

    private func drink(on eventId: String, at time: Date, quantity: Int = 1,
                       volume: Double? = nil) -> DrinkEntry {
        DrinkEntry(id: newId(), eventId: eventId, drinkTypeId: "beer", timestamp: time,
                   quantity: quantity, comment: nil, volumeOverrideMl: volume, abvOverride: nil)
    }

    /// An app holding only these nights and logs, signed out, with a fixed profile.
    private func app(nights: [NightEvent], entries: [DrinkEntry] = [], water: [WaterEntry] = [],
                     food: [FoodEntry] = []) -> AppLifecycle {
        let state = AppLifecycle()
        state.session.currentUserId = nil
        state.nightStore.events = nights
        state.nightStore.entries = entries
        state.nightStore.waterEntries = water
        state.nightStore.foodEntries = food
        state.drinkCatalog.customDrinkTypes = []
        state.profileStore.userProfile = Self.profile
        state.liveNight.activeWarnings = []
        state.nightStore.drinkUndo.entry = nil
        state.nightStore.waterUndo.entry = nil
        return state
    }

    /// Takes this suite's logs back out of the app's files.
    private func removeSaved() {
        let ds = DataStore.shared
        ds.saveEntries(ds.loadEntries().filter { !$0.eventId.hasPrefix(Self.prefix) })
        ds.saveWaterEntries(ds.loadWaterEntries().filter { !$0.eventId.hasPrefix(Self.prefix) })
        ds.saveFoodEntries(ds.loadFoodEntries().filter { !$0.eventId.hasPrefix(Self.prefix) })
    }

    private func savedDrink(_ id: String) -> DrinkEntry? {
        DataStore.shared.loadEntries().first { $0.id == id }
    }

    // MARK: - Drinks

    @Test func addingADrinkKeepsItSavesItAndOffersUndo() throws {
        defer { removeSaved() }
        let n = night()
        let state = app(nights: [n])
        state.liveNight.bacTick = .distantPast

        let id = state.nightOps.addDrink(eventId: n.id, drinkTypeId: "beer", quantity: 2, comment: "c",
                                volumeOverride: 500, abvOverride: 6, servingSizeLabel: "Pint")

        let entry = try #require(state.nightStore.entries.first { $0.id == id })
        #expect(state.nightStore.entries.count == 1)
        #expect(entry.eventId == n.id)
        #expect(entry.drinkTypeId == "beer")
        #expect(entry.quantity == 2)
        #expect(entry.comment == "c")
        #expect(entry.volumeOverrideMl == 500)
        #expect(entry.abvOverride == 6)
        #expect(entry.servingSizeLabel == "Pint")
        #expect(abs(entry.timestamp.timeIntervalSinceNow) < 60)
        #expect(state.nightStore.drinkUndo.entry?.id == id)
        #expect(state.liveNight.bacTick > .distantPast)
        let saved = try #require(savedDrink(id))
        #expect(saved.quantity == 2)
        #expect(saved.servingSizeLabel == "Pint")
    }

    @Test func editingADrinkReplacesItInMemoryAndOnDisk() throws {
        defer { removeSaved() }
        let n = night()
        let state = app(nights: [n])
        let id = state.nightOps.addDrink(eventId: n.id, drinkTypeId: "beer")
        var edited = try #require(state.nightStore.entries.first { $0.id == id })
        edited.quantity = 3
        edited.volumeOverrideMl = 710

        state.nightOps.updateEntry(edited)

        #expect(state.nightStore.entries.count == 1)
        #expect(state.nightStore.entries.first?.quantity == 3)
        #expect(state.nightStore.entries.first?.volumeOverrideMl == 710)
        #expect(savedDrink(id)?.quantity == 3)
        #expect(savedDrink(id)?.volumeOverrideMl == 710)
    }

    @Test func deletingADrinkRemovesItAndClearsItsUndoAndWarnings() {
        defer { removeSaved() }
        let n = night()
        let state = app(nights: [n])
        let id = state.nightOps.addDrink(eventId: n.id, drinkTypeId: "beer")
        state.liveNight.activeWarnings = [DrinkWarning(kind: .pace, title: "t", message: "m", severity: .warn)]

        state.nightOps.deleteEntry(id)

        #expect(state.nightStore.entries.isEmpty)
        #expect(state.nightStore.drinkUndo.entry == nil)
        #expect(state.liveNight.activeWarnings.isEmpty)
        #expect(savedDrink(id) == nil)
    }

    @Test func deletingAnotherDrinkKeepsTheUndoOfTheLastOne() {
        defer { removeSaved() }
        let n = night()
        let state = app(nights: [n])
        let first = state.nightOps.addDrink(eventId: n.id, drinkTypeId: "beer")
        let second = state.nightOps.addDrink(eventId: n.id, drinkTypeId: "beer")

        state.nightOps.deleteEntry(first)

        #expect(state.nightStore.entries.map(\.id) == [second])
        #expect(state.nightStore.drinkUndo.entry?.id == second)
    }

    @Test func undoTakesTheLastDrinkBackOut() {
        defer { removeSaved() }
        let n = night()
        let state = app(nights: [n])
        let kept = state.nightOps.addDrink(eventId: n.id, drinkTypeId: "beer")
        let undone = state.nightOps.addDrink(eventId: n.id, drinkTypeId: "beer")

        state.nightOps.undoLastEntry()

        #expect(state.nightStore.entries.map(\.id) == [kept])
        #expect(state.nightStore.drinkUndo.entry == nil)
        #expect(savedDrink(undone) == nil)
        #expect(savedDrink(kept) != nil)
    }

    @Test func restoringADrinkPutsItBackOnceAndOnlyOnAKnownNight() throws {
        defer { removeSaved() }
        let n = night()
        let state = app(nights: [n])
        let id = state.nightOps.addDrink(eventId: n.id, drinkTypeId: "beer")
        let entry = try #require(state.nightStore.entries.first { $0.id == id })
        state.nightOps.deleteEntry(id)
        state.liveNight.bacTick = .distantPast

        state.nightOps.restoreEntry(entry)
        state.nightOps.restoreEntry(entry)

        #expect(state.nightStore.entries.filter { $0.id == id }.count == 1)
        #expect(savedDrink(id) != nil)
        // A restore is not a new drink: no undo toast.
        #expect(state.nightStore.drinkUndo.entry == nil)
        // The running night's clock moves to the restored drink.
        #expect(state.liveNight.bacTick > .distantPast)

        let stray = drink(on: newId(), at: Date())
        state.nightOps.restoreEntry(stray)
        #expect(!state.nightStore.entries.contains { $0.id == stray.id })
        #expect(savedDrink(stray.id) == nil)
    }

    // MARK: - Water

    @Test func addingWaterKeepsItSavesItAndOffersUndo() throws {
        defer { removeSaved() }
        let n = night()
        let state = app(nights: [n])

        state.nightOps.addWater(eventId: n.id, volumeMl: 330)

        let water = try #require(state.nightStore.waterEntries.first)
        #expect(state.nightStore.waterEntries.count == 1)
        #expect(water.eventId == n.id)
        #expect(water.volumeMl == 330)
        #expect(abs(water.timestamp.timeIntervalSinceNow) < 60)
        #expect(state.nightStore.waterUndo.entry?.id == water.id)
        #expect(DataStore.shared.loadWaterEntries().contains { $0.id == water.id && $0.volumeMl == 330 })
    }

    @Test func waterDefaultsToAGlass() {
        defer { removeSaved() }
        let n = night()
        let state = app(nights: [n])

        state.nightOps.addWater(eventId: n.id)

        #expect(state.nightStore.waterEntries.first?.volumeMl == 250)
    }

    @Test func deletingWaterRemovesItAndItsUndo() throws {
        defer { removeSaved() }
        let n = night()
        let state = app(nights: [n])
        state.nightOps.addWater(eventId: n.id)
        let id = try #require(state.nightStore.waterEntries.first?.id)

        state.nightOps.deleteWaterEntry(id)

        #expect(state.nightStore.waterEntries.isEmpty)
        #expect(state.nightStore.waterUndo.entry == nil)
        #expect(!DataStore.shared.loadWaterEntries().contains { $0.id == id })
    }

    @Test func undoTakesTheLastWaterBackOut() throws {
        defer { removeSaved() }
        let n = night()
        let state = app(nights: [n])
        state.nightOps.addWater(eventId: n.id)
        let id = try #require(state.nightStore.waterEntries.first?.id)

        state.nightOps.undoLastWaterEntry()

        #expect(state.nightStore.waterEntries.isEmpty)
        #expect(state.nightStore.waterUndo.entry == nil)
        #expect(!DataStore.shared.loadWaterEntries().contains { $0.id == id })
    }

    @Test func restoringWaterPutsItBackOnceAndOnlyOnAKnownNight() throws {
        defer { removeSaved() }
        let n = night()
        let state = app(nights: [n])
        state.nightOps.addWater(eventId: n.id)
        let water = try #require(state.nightStore.waterEntries.first)
        state.nightOps.deleteWaterEntry(water.id)

        state.nightOps.restoreWaterEntry(water)
        state.nightOps.restoreWaterEntry(water)

        #expect(state.nightStore.waterEntries.map(\.id) == [water.id])
        #expect(DataStore.shared.loadWaterEntries().contains { $0.id == water.id })

        let stray = WaterEntry(id: newId(), eventId: newId(), timestamp: Date(), volumeMl: 250)
        state.nightOps.restoreWaterEntry(stray)
        #expect(!state.nightStore.waterEntries.contains { $0.id == stray.id })
    }

    // MARK: - Food

    @Test func foodIsLoggedListedRemovedAndRestored() throws {
        defer { removeSaved() }
        let n = night()
        let other = night()
        let otherFood = FoodEntry(id: newId(), eventId: other.id, type: .fullMeal, timestamp: Date())
        let state = app(nights: [n, other], food: [otherFood])

        state.nightOps.addFoodEntry(eventId: n.id, type: .snack)

        let food = try #require(state.nightStore.food(on: n.id).first)
        #expect(state.nightStore.food(on: n.id).count == 1)
        #expect(food.type == .snack)
        #expect(abs(food.timestamp.timeIntervalSinceNow) < 60)
        #expect(state.nightStore.food(on: other.id).map(\.id) == [otherFood.id])
        #expect(DataStore.shared.loadFoodEntries().contains { $0.id == food.id && $0.type == .snack })

        state.nightOps.deleteFoodEntry(food.id)
        #expect(state.nightStore.food(on: n.id).isEmpty)
        #expect(!DataStore.shared.loadFoodEntries().contains { $0.id == food.id })

        state.nightOps.restoreFoodEntry(food)
        state.nightOps.restoreFoodEntry(food)
        #expect(state.nightStore.food(on: n.id).map(\.id) == [food.id])
        #expect(DataStore.shared.loadFoodEntries().contains { $0.id == food.id })

        let stray = FoodEntry(id: newId(), eventId: newId(), type: .snack, timestamp: Date())
        state.nightOps.restoreFoodEntry(stray)
        #expect(!state.nightStore.foodEntries.contains { $0.id == stray.id })
    }

    // MARK: - A night's removal

    @Test func deletingANightTakesItsLogsWithIt() {
        defer { removeSaved() }
        let gone = night(start: Date().addingTimeInterval(-86_400), end: Date().addingTimeInterval(-80_000))
        let kept = night(start: Date().addingTimeInterval(-3600))
        let state = app(
            nights: [gone, kept],
            entries: [drink(on: gone.id, at: gone.startTime), drink(on: kept.id, at: kept.startTime)],
            water: [WaterEntry(id: newId(), eventId: gone.id, timestamp: gone.startTime, volumeMl: 250),
                    WaterEntry(id: newId(), eventId: kept.id, timestamp: kept.startTime, volumeMl: 250)],
            food: [FoodEntry(id: newId(), eventId: gone.id, type: .snack, timestamp: gone.startTime),
                   FoodEntry(id: newId(), eventId: kept.id, type: .snack, timestamp: kept.startTime)]
        )

        state.nightOps.deleteEvent(gone.id)

        #expect(state.nightStore.events.map(\.id) == [kept.id])
        #expect(state.nightStore.entries.map(\.eventId) == [kept.id])
        #expect(state.nightStore.waterEntries.map(\.eventId) == [kept.id])
        #expect(state.nightStore.foodEntries.map(\.eventId) == [kept.id])
    }

    // MARK: - The running night and its totals

    @Test func theActiveNightIsMyRunningOne() {
        let ended = night(start: Date().addingTimeInterval(-86_400), end: Date().addingTimeInterval(-80_000))
        let someoneElses = night(userId: "nightchar-someone-else")
        let mine = night()
        let state = app(nights: [ended, someoneElses, mine])

        #expect(state.nightStore.activeEvent?.id == mine.id)

        state.nightStore.events = [ended, someoneElses]
        #expect(state.nightStore.activeEvent == nil)
    }

    @Test func totalsCountOnlyTheNightsOwnDrinks() {
        let n = night()
        let other = night()
        let state = app(nights: [n, other], entries: [
            drink(on: n.id, at: n.startTime, quantity: 2),
            drink(on: n.id, at: n.startTime.addingTimeInterval(600), volume: 710),
            drink(on: other.id, at: other.startTime, quantity: 5),
        ])

        #expect(state.nightStore.totalDrinks(for: n.id) == 3)
        // 153 kcal per 355 ml beer: two of them, then one twice the size.
        #expect(abs(state.nightStore.totalCalories(for: n.id) - 612) < 1e-9)
        #expect(state.nightStore.totalDrinks(for: newId()) == 0)
        #expect(state.nightStore.totalCalories(for: newId()) == 0)
    }

    @Test func peakAndCurrentBACReadTheNightAsTheCalculatorDoes() {
        let start = Date().addingTimeInterval(-90 * 60)
        let n = night(start: start, stomach: .snack, stomachAt: start.addingTimeInterval(-1800))
        let other = night()
        let entries = [
            drink(on: n.id, at: start, quantity: 2),
            drink(on: n.id, at: start.addingTimeInterval(40 * 60)),
            drink(on: other.id, at: other.startTime, quantity: 4),
        ]
        let food = [FoodEntry(id: newId(), eventId: n.id, type: .fullMeal, timestamp: start.addingTimeInterval(20 * 60))]
        let water = [WaterEntry(id: newId(), eventId: n.id, timestamp: start.addingTimeInterval(30 * 60), volumeMl: 250)]
        let state = app(nights: [n, other], entries: entries, water: water, food: food)
        let mine = entries.filter { $0.eventId == n.id }
        let types = DrinkType.mergedWith(custom: [])

        // The peak is the top of the night's curve with its food and stomach, the one the night
        // screen and the summary draw; the drinks alone would peak higher.
        let curve = BACCalculator.bacTimeline(
            entries: mine, drinkTypes: types, profile: Self.profile, eventStart: start,
            stomachState: .snack, stomachStateTimestamp: start.addingTimeInterval(-1800), foodEntries: food
        )
        let expectedPeak = curve.map(\.bac).max() ?? 0
        #expect(abs(state.nightStore.peakBAC(for: n) - expectedPeak) < 1e-12)
        #expect(expectedPeak > 0)
        let drinksOnly = BACCalculator.bacTimeline(
            entries: mine, drinkTypes: types, profile: Self.profile, eventStart: start
        ).map(\.bac).max() ?? 0
        #expect(expectedPeak < drinksOnly)

        let now = state.nightStore.currentBAC(for: n.id)
        let expectedNow = BACCalculator.currentBAC(
            entries: mine, waterEntries: water, drinkTypes: types, profile: Self.profile,
            eventStart: start, stomachState: .snack,
            stomachStateTimestamp: start.addingTimeInterval(-1800), foodEntries: food
        )
        #expect(abs(now - expectedNow) < 1e-6)
        #expect(now > 0)
        #expect(state.nightStore.currentBAC(for: newId()) == 0)
    }

    @Test func aNightWithoutAStomachStateReadsAsEmptyFromItsStart() {
        let start = Date().addingTimeInterval(-60 * 60)
        let n = night(start: start)
        let entries = [drink(on: n.id, at: start.addingTimeInterval(5 * 60))]
        let state = app(nights: [n], entries: entries)

        let expected = BACCalculator.currentBAC(
            entries: entries, waterEntries: [], drinkTypes: DrinkType.mergedWith(custom: []),
            profile: Self.profile, eventStart: start, stomachState: .empty,
            stomachStateTimestamp: start, foodEntries: []
        )
        #expect(abs(state.nightStore.currentBAC(for: n.id) - expected) < 1e-6)
    }

    // MARK: - BAC and the gulp rule

    @Test func aDrinkFinishedInOneGoIsAbsorbedAtOnce() {
        // The owner's rule: a drink followed by another inside its drinking time was
        // gulped, and all of it is in the blood at once.
        let now = Date()
        let gulped = night(start: now.addingTimeInterval(-600))
        let sipped = night(start: now.addingTimeInterval(-600))
        let state = app(nights: [gulped, sipped], entries: [
            drink(on: gulped.id, at: now.addingTimeInterval(-180)),
            drink(on: gulped.id, at: now.addingTimeInterval(-120)),
            drink(on: sipped.id, at: now.addingTimeInterval(-180)),
        ])

        #expect(state.nightStore.currentBAC(for: gulped.id) > 0.02)
        #expect(state.nightStore.currentBAC(for: sipped.id) < 0.01)
    }

    // MARK: - Before a drink

    @Test func theProjectedPeakLooksAheadWithTheNextDrink() {
        let now = Date()
        let n = night(start: now.addingTimeInterval(-3600))
        let state = app(nights: [n], entries: [drink(on: n.id, at: now.addingTimeInterval(-50 * 60))])

        let without = state.nightStore.projectedPeakBAC(forEventId: n.id, now: now)
        let with = state.nightStore.projectedPeakBAC(forEventId: n.id, addingDrinkTypeId: "beer", now: now)

        #expect(without > 0)
        #expect(with > without)
        #expect(state.nightStore.projectedPeakBAC(forEventId: newId(), addingDrinkTypeId: "beer") == 0)
    }

    @Test func aDriverIsWarnedBeforeAnyDrinkOverTheLine() throws {
        let n = night(drivingMode: true, bacLimit: 0)
        let state = app(nights: [n])

        let warning = try #require(state.nightStore.drinkWarning(for: beer, size: nil, event: n))

        #expect(warning.thresholdLabel == "driving limit")
        #expect(abs(warning.threshold - BACCalculator.bacFloor) < 1e-12)
        #expect(warning.projectedBAC > warning.threshold)
        #expect(warning.currentBAC < 1e-9)
        #expect(warning.waitMinutes >= 1)
    }

    @Test func aDrinkThatCrossesTheCeilingIsWarned() throws {
        let n = night(targetBAC: 0.01)
        let state = app(nights: [n])

        let warning = try #require(state.nightStore.drinkWarning(for: beer, size: nil, event: n))

        #expect(warning.thresholdLabel == "your ceiling")
        #expect(warning.threshold == 0.01)
    }

    @Test func aDrinkUnderEveryLineIsNotWarned() {
        let n = night()
        let state = app(nights: [n])

        #expect(state.nightStore.drinkWarning(for: beer, size: nil, event: n) == nil)
    }

    // MARK: - Warnings after a drink

    /// A driving night whose limit sits just above where this night's BAC would be without
    /// its food, a beer 25 minutes in. Returns the night and the BAC without the food.
    private func drivingNightNearItsLimit(eatenAt meal: Date?) -> (night: NightEvent, state: AppLifecycle, bacWithoutFood: Double) {
        let now = Date()
        let start = now.addingTimeInterval(-40 * 60)
        let earlier = night(start: start)
        let beerAt = now.addingTimeInterval(-25 * 60)
        let drinks = [drink(on: earlier.id, at: beerAt)]
        let bacWithoutFood = BACCalculator.currentBAC(
            entries: drinks, waterEntries: [], drinkTypes: DrinkType.mergedWith(custom: []),
            profile: Self.profile, eventStart: start
        )
        // The "approaching" band is 80% to 100% of the limit: without food the night sits
        // at 95% of it.
        var n = earlier
        n.drivingMode = true
        n.bacLimit = bacWithoutFood / 0.95
        let food = meal.map { [FoodEntry(id: newId(), eventId: n.id, type: .fullMeal, timestamp: $0)] } ?? []
        let state = app(nights: [n], entries: [drink(on: n.id, at: beerAt)], food: food)
        return (n, state, bacWithoutFood)
    }

    @Test func aDriverNearTheLimitIsWarnedAfterADrink() {
        defer { removeSaved() }
        let (n, state, _) = drivingNightNearItsLimit(eatenAt: nil)

        state.nightOps.addDrink(eventId: n.id, drinkTypeId: "beer")

        #expect(state.liveNight.activeWarnings.contains { $0.kind == .bacApproach })
    }

    @Test func theWarningsAfterADrinkCountFoodAsTheScreenDoes() throws {
        defer { removeSaved() }
        let (n, state, bacWithoutFood) = drivingNightNearItsLimit(eatenAt: Date().addingTimeInterval(-30 * 60))
        let limit = try #require(n.bacLimit)
        // The screen counts the meal: it reads well under the approaching band.
        let onScreen = state.nightStore.currentBAC(for: n.id)
        try #require(onScreen < 0.8 * limit * 0.98)
        try #require(onScreen < bacWithoutFood)

        state.nightOps.addDrink(eventId: n.id, drinkTypeId: "beer")

        #expect(!state.liveNight.activeWarnings.contains { $0.kind == .bacApproach })
    }

    // MARK: - The night as the Nights and Summary screens read it

    @Test func aNightsReviewHoldsOnlyItsOwnLogs() {
        let start = Date().addingTimeInterval(-6 * 3600)
        let n = night(start: start, end: start.addingTimeInterval(4 * 3600))
        let other = night()
        let state = app(
            nights: [n, other],
            entries: [drink(on: n.id, at: start, quantity: 2),
                      drink(on: n.id, at: start.addingTimeInterval(3600)),
                      drink(on: other.id, at: other.startTime, quantity: 6)],
            water: [WaterEntry(id: newId(), eventId: n.id, timestamp: start, volumeMl: 250),
                    WaterEntry(id: newId(), eventId: other.id, timestamp: other.startTime, volumeMl: 250)],
            food: [FoodEntry(id: newId(), eventId: other.id, type: .snack, timestamp: other.startTime)]
        )

        let review = state.nightStore.nightReview(for: n)

        #expect(review.drinkCount == 3)
        #expect(review.waters.count == 1)
        #expect(review.foods.isEmpty)
        #expect(abs(review.calories - 459) < 1e-9)
        #expect((review.peak?.bac ?? 0) > 0)
    }

    // MARK: - Saved nights, in today's file format

    @Test func savedNightsAreReadFromTodaysFiles() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("nightchar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = [
            "siptrack_events": """
            [{"id":"n1","userId":"u1","name":"Friday","startTime":"2026-12-12T21:00:00Z",\
            "endTime":"2026-12-13T02:00:00Z","drivingMode":false,"createdAt":"2026-12-12T21:00:00Z",\
            "stomachState":"snack","stomachStateTimestamp":"2026-12-12T20:30:00Z"}]
            """,
            "siptrack_entries": """
            [{"id":"d1","eventId":"n1","drinkTypeId":"beer","timestamp":"2026-12-12T21:10:00Z","quantity":2},\
            {"id":"d2","eventId":"n1","drinkTypeId":"wine","timestamp":"2026-12-12T22:00:00Z","quantity":1,\
            "comment":"rosé","volumeOverrideMl":200,"abvOverride":13,"servingSizeLabel":"Large"}]
            """,
            "siptrack_water": """
            [{"id":"w1","eventId":"n1","timestamp":"2026-12-12T22:30:00Z","volumeMl":250}]
            """,
            "siptrack_food": """
            [{"id":"f1","eventId":"n1","type":"fullMeal","timestamp":"2026-12-12T21:30:00Z"}]
            """,
        ]
        for (key, json) in files {
            try Data(json.utf8).write(to: folder.appendingPathComponent("\(key).json"))
        }
        let store = DataStore(directory: folder)
        let iso = ISO8601DateFormatter()

        let events = store.loadEvents()
        #expect(events.count == 1)
        #expect(events.first?.name == "Friday")
        #expect(events.first?.stomachState == .snack)
        #expect(events.first?.endTime == iso.date(from: "2026-12-13T02:00:00Z"))
        #expect(events.first?.incognito == nil)

        let entries = store.loadEntries()
        #expect(entries.map(\.id) == ["d1", "d2"])
        #expect(entries.first?.quantity == 2)
        #expect(entries.first?.timestamp == iso.date(from: "2026-12-12T21:10:00Z"))
        #expect(entries.first?.servingSizeLabel == nil)
        #expect(entries.last?.comment == "rosé")
        #expect(entries.last?.volumeOverrideMl == 200)
        #expect(entries.last?.abvOverride == 13)
        #expect(entries.last?.servingSizeLabel == "Large")

        #expect(store.loadWaterEntries().map(\.volumeMl) == [250])
        #expect(store.loadFoodEntries().map(\.type) == [.fullMeal])
    }

    @Test func drinksAreSavedInTodaysFileFormat() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("nightchar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DataStore(directory: folder)
        let at = try #require(ISO8601DateFormatter().date(from: "2026-12-12T21:10:00Z"))

        store.addEntry(DrinkEntry(id: "d1", eventId: "n1", drinkTypeId: "beer", timestamp: at,
                                  quantity: 2, comment: nil, volumeOverrideMl: nil, abvOverride: nil))
        store.addWaterEntry(WaterEntry(id: "w1", eventId: "n1", timestamp: at, volumeMl: 250))
        store.addFoodEntry(FoodEntry(id: "f1", eventId: "n1", type: .snack, timestamp: at))

        let entries = try String(contentsOf: folder.appendingPathComponent("siptrack_entries.json"), encoding: .utf8)
        #expect(entries.contains("\"timestamp\":\"2026-12-12T21:10:00Z\""))
        #expect(entries.contains("\"drinkTypeId\":\"beer\""))
        #expect(entries.contains("\"quantity\":2"))
        let water = try String(contentsOf: folder.appendingPathComponent("siptrack_water.json"), encoding: .utf8)
        #expect(water.contains("\"volumeMl\":250"))
        let food = try String(contentsOf: folder.appendingPathComponent("siptrack_food.json"), encoding: .utf8)
        #expect(food.contains("\"type\":\"snack\""))
    }
}
