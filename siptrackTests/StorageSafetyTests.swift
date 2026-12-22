import Foundation
import Testing
@testable import siptrack

/// A file that no longer reads whole never costs the history: a record that does not decode
/// is left out on its own, a copy of the file as it was is kept, and the next save keeps
/// everything else.
@MainActor
struct StorageSafetyTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("storage-safety-\(UUID().uuidString)", isDirectory: true)

    private func store() throws -> (DataStore, [DataStore.Unreadable]) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (DataStore(directory: folder), [])
    }

    private func write(_ json: String, key: String) throws {
        try Data(json.utf8).write(to: folder.appendingPathComponent("\(key).json"))
    }

    private func entry(_ id: String) -> String {
        """
        {"id":"\(id)","eventId":"n1","drinkTypeId":"beer","timestamp":"2026-12-05T21:10:00Z","quantity":1}
        """
    }

    @Test func aBrokenRecordIsLeftOutAloneAndTheFileIsKept() throws {
        let (store, _) = try store()
        defer { try? FileManager.default.removeItem(at: folder) }
        var reported: [DataStore.Unreadable] = []
        store.reportUnreadable = { reported.append($0) }
        try write("[\(entry("d1")), {\"id\":\"broken\"}, \(entry("d2"))]", key: "siptrack_entries")

        #expect(store.loadEntries().map(\.id) == ["d1", "d2"])
        #expect(reported == [DataStore.Unreadable(key: "siptrack_entries", droppedRecords: 1)])
        #expect(store.unreadableCopies().count == 1)

        // Reading it again neither copies nor reports it twice.
        _ = store.loadEntries()
        #expect(reported.count == 1)
        #expect(store.unreadableCopies().count == 1)

        // A new drink keeps the two that read.
        store.addEntry(DrinkEntry(id: "d3", eventId: "n1", drinkTypeId: "beer", timestamp: Date(), quantity: 1))
        #expect(store.loadEntries().map(\.id) == ["d1", "d2", "d3"])
    }

    @Test func aFileThatDoesNotReadAtAllIsCopiedBeforeTheNextSave() throws {
        let (store, _) = try store()
        defer { try? FileManager.default.removeItem(at: folder) }
        var reported: [DataStore.Unreadable] = []
        store.reportUnreadable = { reported.append($0) }
        let broken = "[\(entry("d1")), {\"id\":"
        try write(broken, key: "siptrack_entries")

        #expect(store.loadEntries().isEmpty)
        #expect(reported == [DataStore.Unreadable(key: "siptrack_entries", droppedRecords: nil)])
        let copy = try #require(store.unreadableCopies().first)
        #expect(try String(contentsOf: copy, encoding: .utf8) == broken)

        store.addEntry(DrinkEntry(id: "d2", eventId: "n1", drinkTypeId: "beer", timestamp: Date(), quantity: 1))
        // The original records are still in the copy after the save.
        #expect(try String(contentsOf: copy, encoding: .utf8) == broken)
    }

    /// A copy kept by an earlier version, whose records this version reads.
    private func keptCopy(_ records: [String]) throws -> URL {
        let copy = folder.appendingPathComponent("siptrack_entries.unreadable-000000000000.json")
        try Data("[\(records.joined(separator: ","))]".utf8).write(to: copy)
        return copy
    }

    @Test func recordsThatReadNowComeBackOnTheirOwn() throws {
        let (store, _) = try store()
        defer { try? FileManager.default.removeItem(at: folder) }
        try write("[\(entry("d1"))]", key: "siptrack_entries")
        let copy = try keptCopy([entry("d1"), entry("d9"), "{\"id\":\"broken\"}"])

        #expect(store.loadEntries().map(\.id) == ["d1", "d9"])
        // The copy keeps only what still does not read; the file has the rest.
        #expect(try String(contentsOf: copy, encoding: .utf8) == "[{\"id\":\"broken\"}]")
        #expect(DataStore(directory: folder).loadEntries().map(\.id) == ["d1", "d9"])

        // Once deleted, a recovered drink stays deleted.
        store.deleteEntry("d9")
        #expect(store.loadEntries().map(\.id) == ["d1"])
    }

    @Test func aCopyThatReadsWholeGoes() throws {
        let (store, _) = try store()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try keptCopy([entry("d9")])
        #expect(store.loadEntries().map(\.id) == ["d9"])
        #expect(store.unreadableCopies().isEmpty)
    }

    @Test func nothingIsRecoveredWhileWritesAreHeld() throws {
        let (store, _) = try store()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try keptCopy([entry("d9")])
        store.holdsWrites = true
        #expect(store.loadEntries().isEmpty)
        #expect(store.unreadableCopies().count == 1)
    }

    @Test func aMissingFileIsEmptyAndNothingIsReported() throws {
        let (store, _) = try store()
        defer { try? FileManager.default.removeItem(at: folder) }
        var reported: [DataStore.Unreadable] = []
        store.reportUnreadable = { reported.append($0) }
        #expect(store.loadEntries().isEmpty)
        #expect(store.loadEvents().isEmpty)
        #expect(reported.isEmpty)
        #expect(store.unreadableCopies().isEmpty)
    }

    @Test func signingOutRemovesTheCopies() throws {
        let (store, _) = try store()
        defer { try? FileManager.default.removeItem(at: folder) }
        try write("not json", key: "siptrack_events")
        _ = store.loadEvents()
        #expect(store.unreadableCopies().count == 1)
        store.clearForSignOut()
        #expect(store.unreadableCopies().isEmpty)
    }
}
