import Foundation
import Testing
@testable import siptrack

/// What another device's edits and deletes do here: they arrive when this phone has nothing of
/// its own on its way, and a pull never removes what was not uploaded yet.
@MainActor
struct CrossDeviceSyncTests {
    private let folder: URL
    private let disk: DataStore
    private let start = Date(timeIntervalSince1970: 1_796_000_000)

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("crossdevice-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        disk = DataStore(directory: folder)
    }

    private func store() -> NightStore {
        let night = NightStore(storage: disk)
        night.sources = NightSources(uid: { "me" })
        night.load()
        return night
    }

    private func ended(_ id: String, notes: String? = nil) -> NightEvent {
        NightEvent(id: id, userId: "me", name: nil, startTime: start, endTime: start.addingTimeInterval(3600),
                   drivingMode: false, bacLimit: nil, notes: notes, aiReport: nil, createdAt: start)
    }

    private func drink(_ id: String, on night: String, quantity: Int = 1) -> DrinkEntry {
        DrinkEntry(id: id, eventId: night, drinkTypeId: "beer", timestamp: start.addingTimeInterval(60),
                   quantity: quantity, comment: nil, volumeOverrideMl: nil, abvOverride: nil)
    }

    /// A night this phone sent and the account confirmed.
    private func uploaded(_ night: NightStore, _ key: CloudLedger.Key) {
        night.finishCloudWrite(key, write: night.beginCloudWrite(key))
    }

    // MARK: - A night's water, food, stomach and target

    private func glass(_ id: String, on night: String) -> WaterEntry {
        WaterEntry(id: id, eventId: night, timestamp: start.addingTimeInterval(120), volumeMl: 250)
    }

    private func meal(_ id: String, on night: String) -> FoodEntry {
        FoodEntry(id: id, eventId: night, type: .fullMeal, timestamp: start.addingTimeInterval(30))
    }

    @Test func aNightComesWithTheWaterFoodAndStomachLoggedOnAnotherPhone() {
        let night = store()
        var cloud = ended("n1")
        (cloud.stomachState, cloud.targetBAC) = (.snack, 0.06)
        let logs = CloudNightLogs(water: [glass("w1", on: "n1")], food: [meal("f1", on: "n1")])

        #expect(night.mergeCloudEvents([cloud], logs: ["n1": logs], allIds: ["n1"]).changed)

        #expect(night.water(on: "n1").map(\.id) == ["w1"])
        #expect(night.food(on: "n1").map(\.id) == ["f1"])
        #expect(night.events.first?.stomachState == .snack && night.events.first?.targetBAC == 0.06)
        // And they were saved: the next launch has them.
        #expect(store().water(on: "n1").count == 1 && store().food(on: "n1").count == 1)
    }

    @Test func aGlassRemovedElsewhereGoesHereAndOneAddedComes() {
        let night = store()
        night.events = [ended("n1")]
        night.waterEntries = [glass("w1", on: "n1"), glass("other", on: "n2")]
        uploaded(night, .night("n1"))

        let logs = CloudNightLogs(water: [glass("w2", on: "n1")])
        #expect(night.mergeCloudEvents([ended("n1")], logs: ["n1": logs], allIds: ["n1"]).changed)

        #expect(night.waterEntries.map(\.id).sorted() == ["other", "w2"])
    }

    @Test func aNightAnOlderAppWroteKeepsThisPhonesWaterAndFood() {
        let night = store()
        night.events = [ended("n1")]
        night.waterEntries = [glass("w1", on: "n1")]
        night.foodEntries = [meal("f1", on: "n1")]
        uploaded(night, .night("n1"))

        #expect(!night.mergeCloudEvents([ended("n1")], allIds: ["n1"]).changed)
        #expect(night.water(on: "n1").count == 1 && night.food(on: "n1").count == 1)
    }

    @Test func theRunningNightKeepsItsOwnWaterWhateverAPullSays() {
        let night = store()
        var running = ended("n1")
        running.endTime = nil
        night.events = [running]
        night.waterEntries = [glass("w1", on: "n1")]
        uploaded(night, .night("n1"))

        night.mergeCloudEvents([running], logs: ["n1": CloudNightLogs()], allIds: ["n1"])

        #expect(night.water(on: "n1").map(\.id) == ["w1"])
    }

    @Test func aNightsLogsAreReadFromItsDocument() {
        let doc: [String: Any] = [
            "water": [["id": "w1", "at": 1_796_000_000_000.0, "ml": 300.0], ["id": "bad"]],
            "food": [["id": "f1", "at": 1_796_000_000_000.0, "type": "snack"], ["id": "f2", "at": 1.0, "type": "pizza"]],
        ]
        let logs = FirebaseManager.nightLogs(doc, eventId: "n1")
        #expect(logs?.water.map(\.volumeMl) == [300] && logs?.water.first?.eventId == "n1")
        #expect(logs?.food.map(\.type) == [.snack])
        // A night an older app wrote, without the fields: nothing is known, not "none".
        #expect(FirebaseManager.nightLogs(["started_at": 1.0], eventId: "n1") == nil)
    }

    // MARK: - Nights

    @Test func aNightDeletedElsewhereIsReportedOnceTheServerSaysSo() {
        let night = store()
        night.events = [ended("n1"), ended("n2")]
        uploaded(night, .night("n1"))

        // A cached read proves nothing.
        #expect(night.mergeCloudEvents([], allIds: nil).deletedElsewhere.isEmpty)
        // n2 was never known to be in the account: it stays.
        #expect(night.mergeCloudEvents([], allIds: []).deletedElsewhere == ["n1"])
    }

    @Test func aNightNotUploadedYetIsNeverDeletedByAPull() {
        let night = store()
        night.events = [ended("n1")]
        _ = night.beginCloudWrite(.night("n1"))   // on its way, not confirmed

        #expect(night.mergeCloudEvents([], allIds: []).deletedElsewhere.isEmpty)
    }

    @Test func theRunningNightIsNeverDeletedByAPull() {
        let night = store()
        var running = ended("n1")
        running.endTime = nil
        night.events = [running]
        uploaded(night, .night("n1"))

        #expect(night.mergeCloudEvents([], allIds: []).deletedElsewhere.isEmpty)
    }

    @Test func anEditElsewhereArrivesUnlessThisPhoneHasOneOnItsWay() {
        let night = store()
        night.events = [ended("n1", notes: "here")]
        uploaded(night, .night("n1"))

        _ = night.beginCloudWrite(.night("n1"))
        night.mergeCloudEvents([ended("n1", notes: "there")], allIds: ["n1"])
        #expect(night.events.first?.notes == "here")

        uploaded(night, .night("n1"))
        let merge = night.mergeCloudEvents([ended("n1", notes: "there")], allIds: ["n1"])
        #expect(merge.changed)
        #expect(night.events.first?.notes == "there")
        #expect(disk.loadEvents().first?.notes == "there")
    }

    @Test func aNightNeverKnownToBeUploadedKeepsThisPhonesCopyAndGoesUp() {
        let night = store()
        night.events = [ended("n1", notes: "here")]

        let merge = night.mergeCloudEvents([ended("n1", notes: "there")], allIds: ["n1"])

        #expect(night.events.first?.notes == "here")
        #expect(merge.needsSending.map(\.id) == ["n1"])
        #expect(night.cloudLedger.isInCloud(.night("n1")))
    }

    @Test func aNightDeletedHereIsNotBroughtBackBeforeTheDeleteArrives() {
        let night = store()
        _ = night.beginCloudWrite(.night("n1"))   // the delete, on its way

        night.mergeCloudEvents([ended("n1")], allIds: ["n1"])

        #expect(night.events.isEmpty)
        #expect(night.unsentDeletes == [.night("n1")])
    }

    // MARK: - Drinks

    @Test func aDrinkEditedOrDeletedElsewhereArrives() {
        let night = store()
        night.events = [ended("n1")]
        night.entries = [drink("d1", on: "n1"), drink("d2", on: "n1"), drink("d3", on: "n1")]
        for id in ["d1", "d2"] { uploaded(night, .drink(id)) }

        let merge = night.mergeCloudEntries([drink("d1", on: "n1", quantity: 3)], allIds: ["d1"])

        #expect(merge.changed)
        // d2 was deleted elsewhere; d3 was never uploaded, so it stays.
        #expect(night.entries.map(\.id) == ["d1", "d3"])
        #expect(night.entries.first?.quantity == 3)
        #expect(disk.loadEntries().map(\.id) == ["d1", "d3"])
    }

    @Test func theRunningNightsDrinksAreOnlyAddedTo() {
        let night = store()
        var running = ended("n1")
        running.endTime = nil
        night.events = [running]
        night.entries = [drink("d1", on: "n1")]
        uploaded(night, .drink("d1"))

        night.mergeCloudEntries([drink("d1", on: "n1", quantity: 5), drink("d2", on: "n1")], allIds: ["d1", "d2"])
        #expect(night.entries.map(\.quantity) == [1, 1])

        night.mergeCloudEntries([], allIds: [])
        #expect(night.entries.map(\.id) == ["d1", "d2"])
    }

    @Test func aDrinkOfANightThisPhoneDoesNotHoldIsLeftOut() {
        let night = store()
        night.mergeCloudEntries([drink("d1", on: "gone")], allIds: ["d1"])
        #expect(night.entries.isEmpty)
    }

    @Test func aPullDoesNotBringBackADrinkDeletedWhileItRan() {
        let night = store()
        night.events = [ended("n1")]
        uploaded(night, .drink("d1"))
        let fence = night.cloudLedger.writeCount          // the pull starts
        let delete = night.beginCloudWrite(.drink("d1"))   // the drink is deleted here...
        night.finishCloudWrite(.drink("d1"), write: delete, deleted: true)   // ...and that lands

        night.mergeCloudEntries([drink("d1", on: "n1")], allIds: ["d1"], fence: fence)

        #expect(night.entries.isEmpty)
    }

    @Test func aWriteAnEarlierLaunchLeftUnconfirmedIsListed() {
        let night = store()
        _ = night.beginCloudWrite(.night("n1"))
        let next = store()                                  // the app is opened again
        #expect(next.unconfirmedFromBefore == [.night("n1")])
        _ = next.beginCloudWrite(.night("n1"))
        #expect(next.unconfirmedFromBefore.isEmpty)
    }

    // MARK: - The ledger

    @Test func signedOutWritesLeaveTheLedgerAlone() {
        let night = NightStore(storage: disk)
        let write = night.beginCloudWrite(.night("n1"))
        night.finishCloudWrite(.night("n1"), write: write)
        #expect(night.cloudLedger == CloudLedger())
    }

    @Test func onlyTheLatestWriteClearsItsMark() {
        var ledger = CloudLedger()
        let first = ledger.begin(.night("n1"))
        let second = ledger.begin(.night("n1"))
        ledger.finished(.night("n1"), write: first, deleted: false)
        #expect(ledger.isPending(.night("n1")))
        ledger.finished(.night("n1"), write: second, deleted: false)
        #expect(!ledger.isPending(.night("n1")))
        #expect(ledger.isInCloud(.night("n1")))
    }

    @Test func theLedgerIsKeptOnThePhoneAndGoesWithASignOut() {
        let night = store()
        uploaded(night, .night("n1"))
        #expect(store().cloudLedger.isInCloud(.night("n1")))
        disk.clearForSignOut()
        #expect(!store().cloudLedger.isInCloud(.night("n1")))
    }

    @Test func timesAreComparedToTheMillisecond() {
        var a = ended("n1")
        var b = ended("n1")
        a.startTime = start.addingTimeInterval(0.0001)
        b.startTime = start
        #expect(CloudFields.same(a, b))
        b.startTime = start.addingTimeInterval(1)
        #expect(!CloudFields.same(a, b))
    }
}
