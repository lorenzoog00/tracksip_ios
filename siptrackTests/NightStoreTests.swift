import Foundation
import Testing
@testable import siptrack

/// The night's logs on their own, over a folder of the test's: what is kept in memory, what
/// is written, and what one night's calculations are handed.
@MainActor
struct NightStoreTests {
    private let folder: URL
    private let disk: DataStore

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("nightstore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        disk = DataStore(directory: folder)
    }

    private func store() -> NightStore { NightStore(storage: disk) }

    private func drink(_ id: String, on eventId: String, quantity: Int = 1) -> DrinkEntry {
        DrinkEntry(id: id, eventId: eventId, drinkTypeId: "beer", timestamp: Date(), quantity: quantity,
                   comment: nil, volumeOverrideMl: nil, abvOverride: nil)
    }

    private func event(_ id: String) -> NightEvent {
        let start = Date().addingTimeInterval(-3600)
        return NightEvent(id: id, userId: nil, name: nil, startTime: start, endTime: nil, drivingMode: false,
                          bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
    }

    @Test func loadReadsWhatIsOnDisk() {
        disk.saveEntries([drink("d1", on: "n1")])
        disk.saveWaterEntries([WaterEntry(id: "w1", eventId: "n1", timestamp: Date(), volumeMl: 250)])
        disk.saveFoodEntries([FoodEntry(id: "f1", eventId: "n1", type: .snack, timestamp: Date())])
        let night = store()

        night.load()

        #expect(night.entries.map(\.id) == ["d1"])
        #expect(night.waterEntries.map(\.id) == ["w1"])
        #expect(night.foodEntries.map(\.id) == ["f1"])
    }

    @Test func aDrinkIsWrittenEditedAndRemoved() {
        let night = store()

        var entry = night.addDrink(eventId: "n1", drinkTypeId: "beer", quantity: 2, comment: nil,
                                   volumeOverride: nil, abvOverride: nil, servingSizeLabel: nil)
        #expect(disk.loadEntries().map(\.id) == [entry.id])

        entry.quantity = 4
        night.updateDrink(entry)
        #expect(night.entries.first?.quantity == 4)
        #expect(disk.loadEntries().first?.quantity == 4)

        night.deleteDrink(entry.id)
        #expect(night.entries.isEmpty)
        #expect(disk.loadEntries().isEmpty)

        #expect(night.restoreDrink(entry))
        #expect(!night.restoreDrink(entry))
        #expect(night.entries.map(\.id) == [entry.id])
        #expect(disk.loadEntries().map(\.id) == [entry.id])
    }

    @Test func removingADrinkTakesItsUndoDown() {
        let night = store()
        let entry = night.addDrink(eventId: "n1", drinkTypeId: "beer", quantity: 1, comment: nil,
                                   volumeOverride: nil, abvOverride: nil, servingSizeLabel: nil)
        night.drinkUndo.offer(entry)
        #expect(night.drinkUndo.entry?.id == entry.id)

        night.deleteDrink(entry.id)

        #expect(night.drinkUndo.entry == nil)
    }

    @Test func waterAndFoodAreWrittenAndRemoved() {
        let night = store()

        let water = night.addWater(eventId: "n1", volumeMl: 500)
        night.waterUndo.offer(water)
        let food = night.addFood(eventId: "n1", type: .fullMeal)
        #expect(disk.loadWaterEntries().map(\.volumeMl) == [500])
        #expect(disk.loadFoodEntries().map(\.type) == [.fullMeal])
        #expect(night.waterUndo.entry?.id == water.id)

        night.deleteWater(water.id)
        night.deleteFood(food.id)
        #expect(night.waterUndo.entry == nil)
        #expect(disk.loadWaterEntries().isEmpty)
        #expect(disk.loadFoodEntries().isEmpty)

        #expect(night.restoreWater(water))
        #expect(!night.restoreWater(water))
        #expect(night.restoreFood(food))
        #expect(!night.restoreFood(food))
        #expect(disk.loadWaterEntries().map(\.id) == [water.id])
        #expect(disk.loadFoodEntries().map(\.id) == [food.id])
    }

    @Test func aSecondGlassKeepsItsUndo() async throws {
        let night = store()
        night.waterUndo.offer(night.addWater(eventId: "n1", volumeMl: 250))
        let second = night.addWater(eventId: "n1", volumeMl: 250)
        night.waterUndo.offer(second)

        // Long enough for the first glass's cancelled timer to run, far short of 5 seconds.
        try await Task.sleep(for: .milliseconds(300))

        #expect(night.waterUndo.entry?.id == second.id)
    }

    @Test func aSecondDrinkKeepsItsUndo() async throws {
        let night = store()
        let first = night.addDrink(eventId: "n1", drinkTypeId: "beer", quantity: 1, comment: nil,
                                   volumeOverride: nil, abvOverride: nil, servingSizeLabel: nil)
        night.drinkUndo.offer(first)
        let second = night.addDrink(eventId: "n1", drinkTypeId: "beer", quantity: 1, comment: nil,
                                    volumeOverride: nil, abvOverride: nil, servingSizeLabel: nil)
        night.drinkUndo.offer(second)

        try await Task.sleep(for: .milliseconds(300))

        #expect(night.drinkUndo.entry?.id == second.id)
    }

    @Test func takingAnUndoHandsBackItsLogOnce() {
        let undo = UndoOffer<WaterEntry>()
        undo.offer(WaterEntry(id: "w1", eventId: "n1", timestamp: Date(), volumeMl: 250))

        #expect(undo.take()?.id == "w1")
        #expect(undo.take() == nil)
        #expect(undo.entry == nil)
    }

    @Test func theCloudOnlyAddsDrinksThisPhoneLacks() {
        let night = store()
        night.events = [event("n1")]
        night.entries = [drink("d1", on: "n1", quantity: 1)]

        night.mergeCloudEntries([drink("d1", on: "n1", quantity: 9), drink("d2", on: "n1")])

        #expect(night.entries.map(\.id) == ["d1", "d2"])
        #expect(night.entries.first?.quantity == 1)
        #expect(disk.loadEntries().map(\.id) == ["d1", "d2"])
    }

    @Test func aNightsLogHoldsOnlyItsOwn() {
        let night = store()
        night.entries = [drink("d1", on: "n1", quantity: 2), drink("d2", on: "n2", quantity: 3)]
        night.waterEntries = [WaterEntry(id: "w1", eventId: "n2", timestamp: Date(), volumeMl: 250)]
        night.foodEntries = [FoodEntry(id: "f1", eventId: "n1", type: .snack, timestamp: Date())]

        let log = night.log(for: event("n1"))

        #expect(log.entries.map(\.id) == ["d1"])
        #expect(log.water.isEmpty)
        #expect(log.food.map(\.id) == ["f1"])
        #expect(log.stomachState == .empty)
        #expect(log.stomachStateTimestamp == log.event.startTime)
        #expect(NightStats.totalDrinks(log.entries) == 2)
        #expect(abs(NightStats.totalCalories(log.entries, drinkTypes: DrinkType.presets) - 306) < 1e-9)

        night.deleteEvent("n1")
        #expect(night.entries.map(\.id) == ["d2"])
        #expect(night.foodEntries.isEmpty)
        #expect(night.waterEntries.map(\.id) == ["w1"])
    }

    // MARK: - Nights

    private func ended(_ id: String, userId: String?, startedHoursAgo hours: Double) -> NightEvent {
        let start = Date().addingTimeInterval(-hours * 3600)
        return NightEvent(id: id, userId: userId, name: nil, startTime: start, endTime: start.addingTimeInterval(3600),
                          drivingMode: false, bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
    }

    @Test func aNightIsStartedChangedAndRemovedWithItsLogs() throws {
        let night = store()
        let started = night.createEvent(name: "Out", drivingMode: true, bacLimit: 0.05, userId: "me",
                                        startTime: Date()) { $0.targetBAC = 0.06 }
        _ = night.addDrink(eventId: started.id, drinkTypeId: "beer", quantity: 1, comment: nil,
                           volumeOverride: nil, abvOverride: nil, servingSizeLabel: nil)
        #expect(disk.loadEvents().map(\.targetBAC) == [0.06])

        let changed = try #require(night.updateEvent(id: started.id) { $0.notes = "n" })
        #expect(changed.notes == "n")
        #expect(disk.loadEvents().first?.notes == "n")
        #expect(night.updateEvent(id: "unknown") { $0.notes = "x" } == nil)

        night.deleteEvent(started.id)
        #expect(night.events.isEmpty && night.entries.isEmpty)
        #expect(disk.loadEvents().isEmpty && disk.loadEntries().isEmpty)
    }

    @Test func theCloudAddsNightsAndMakesThemIncognitoButNeverPublic() {
        let night = store()
        var mine = event("n1")
        mine.incognito = true
        var shared = event("n2")
        shared.notes = "local"
        night.events = [mine, shared]
        var cloudShared = shared
        cloudShared.notes = "cloud"
        cloudShared.incognito = true
        var cloudMine = mine
        cloudMine.incognito = false

        #expect(night.mergeCloudEvents([cloudMine, cloudShared, event("n3")]).incognitoChanged)

        #expect(night.events.map(\.id) == ["n1", "n2", "n3"])
        #expect(night.events.map(\.incognito) == [true, true, nil])
        #expect(night.events[1].notes == "local")
        #expect(disk.loadEvents().map(\.id) == ["n1", "n2", "n3"])
        #expect(!night.mergeCloudEvents([cloudShared]).incognitoChanged)
    }

    @Test func theRunningAndEndedNightsAreTheSignedInAccounts() {
        let night = store()
        var uid: String? = "me"
        night.sources = NightSources(uid: { uid })
        var running = event("live")
        running.userId = "me"
        var someoneElses = event("theirs")
        someoneElses.userId = "them"
        night.events = [someoneElses, running, ended("old", userId: "me", startedHoursAgo: 48),
                        ended("recent", userId: "me", startedHoursAgo: 24), ended("other", userId: "them", startedHoursAgo: 30)]

        #expect(night.activeEvent?.id == "live")
        #expect(night.visibleEvents.map(\.id) == ["recent", "old"])

        uid = nil
        #expect(night.activeEvent == nil)
        #expect(night.visibleEvents.isEmpty)
    }

    @Test func aNightsNumbersAreItsStatsWithTheSourcesProfileAndDrinks() throws {
        let night = store()
        var profile = UserProfile()
        profile.weightKg = 60
        night.sources = NightSources(profile: { profile })
        let n = event("n1")
        night.events = [n]
        night.entries = [drink("d1", on: "n1", quantity: 2), drink("d2", on: "n2")]
        let log = try #require(night.log(forEventId: "n1"))

        #expect(night.currentBAC(for: "n1") == NightStats.currentBAC(log, drinkTypes: DrinkType.presets, profile: profile))
        #expect(night.peakBAC(for: n) == NightStats.peakBAC(log, drinkTypes: DrinkType.presets, profile: profile))
        #expect(night.totalDrinks(for: "n1") == 2)
        #expect(night.currentBAC(for: "unknown") == 0)
        #expect(night.log(forEventId: "unknown") == nil)
        #expect(night.removalImpact(ofEntry: "d1") != nil)
        #expect(night.removalImpact(ofEntry: "unknown") == nil)
        #expect(night.nightReview(for: n).drinkCount == 2)
    }
}
