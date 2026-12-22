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
