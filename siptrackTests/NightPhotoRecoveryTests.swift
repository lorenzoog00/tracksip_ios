import Foundation
import Testing
@testable import siptrack

/// Night photos saved outside their night's folder, in a test's own folder: they are
/// found, moved without ever being lost, and the older names are listed.
struct NightPhotoRecoveryTests {
    /// Sat 12 Dec 2026, 20:00 UTC.
    private let start = Date(timeIntervalSince1970: 1_797_105_600)
    private var cena: NightPhotoRecovery.Night {
        .init(id: "1797105600000-CENA0001", start: start, end: start.addingTimeInterval(5 * 3600))
    }
    private var today: NightPhotoRecovery.Night {
        .init(id: "1797537600000-TODAY001", start: start.addingTimeInterval(5 * 86400), end: nil)
    }
    private var now: Date { start.addingTimeInterval(5 * 86400 + 3600) }
    /// A folder named like a night's, of a night this app does not know.
    private let orphanName = "0123456789abcdef0123456789abcdef"

    @Test func aPhotoInAnOrphanFolderShowsForTheNightItWasTakenIn() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let orphan = root.appendingPathComponent(orphanName, isDirectory: true)
        let taken = start.addingTimeInterval(2 * 3600)
        let photo = try write(NightPhotoStore.fileName(takenAt: taken), in: orphan)
        let bytes = try Data(contentsOf: photo)
        #expect(NightPhotoStore.assets(eventId: cena.id, root: root).isEmpty)

        let report = NightPhotoRecovery.adopt(root: root, nights: [cena, today], now: now)

        #expect(report.adopted == 1)
        #expect(report.adoptedFromFolders == 1)
        #expect(report.orphanFolders == 1)
        #expect(report.failedMoves == 0)
        let listed = NightPhotoStore.assets(eventId: cena.id, root: root)
        #expect(listed.count == 1)
        #expect(abs((listed.first?.timestamp ?? .distantPast).timeIntervalSince(taken)) < 0.01)
        #expect(NightPhotoStore.assets(eventId: today.id, root: root).isEmpty)
        // Moved whole, and the emptied orphan folder is gone.
        let moved = root.appendingPathComponent(DataStore.nightPhotoFolderName(eventId: cena.id))
            .appendingPathComponent(photo.lastPathComponent)
        #expect(try Data(contentsOf: moved) == bytes)
        #expect(!exists(photo))
        #expect(!exists(orphan))
    }

    @Test func aPhotoOutsideEveryNightStaysWhereItIs() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let orphan = root.appendingPathComponent(orphanName, isDirectory: true)
        let photo = try write(NightPhotoStore.fileName(takenAt: start.addingTimeInterval(-3 * 86400)), in: orphan)
        let bytes = try Data(contentsOf: photo)

        for _ in 0..<2 {
            let report = NightPhotoRecovery.adopt(root: root, nights: [cena, today], now: now)
            #expect(report.adopted == 0)
            #expect(report.orphanPhotos == 1)
            #expect(report.leftInPlace == 1)
        }
        #expect(try Data(contentsOf: photo) == bytes)
        #expect(NightPhotoStore.assets(eventId: cena.id, root: root).isEmpty)
        #expect(NightPhotoStore.assets(eventId: today.id, root: root).isEmpty)
    }

    @Test func aPhotoJustAfterTheNightEndedStillBelongsToIt() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let orphan = root.appendingPathComponent(orphanName, isDirectory: true)
        let end = try #require(cena.end)
        let late = try write(NightPhotoStore.fileName(takenAt: end.addingTimeInterval(10 * 60)), in: orphan)
        let tooLate = try write(NightPhotoStore.fileName(takenAt: end.addingTimeInterval(3 * 3600)), in: orphan)

        let report = NightPhotoRecovery.adopt(root: root, nights: [cena, today], now: now)

        #expect(report.adopted == 1)
        #expect(report.leftInPlace == 1)
        #expect(!exists(late))
        #expect(exists(tooLate))
        #expect(exists(orphan))
        #expect(NightPhotoStore.assets(eventId: cena.id, root: root).count == 1)
    }

    @Test func aPhotoInsideANightGoesToItRatherThanToTheGraceOfAnother() {
        let first = NightPhotoRecovery.Night(id: "a", start: start, end: start.addingTimeInterval(3600))
        let second = NightPhotoRecovery.Night(id: "b", start: start.addingTimeInterval(3600 + 600), end: nil)
        let taken = start.addingTimeInterval(3600 + 900)
        #expect(NightPhotoRecovery.night(for: taken, in: [first, second], now: now)?.id == "b")
        let inGraceOnly = start.addingTimeInterval(3600 + 300)
        #expect(NightPhotoRecovery.night(for: inGraceOnly, in: [first, second], now: now)?.id == "b")
        #expect(NightPhotoRecovery.night(for: start.addingTimeInterval(-86400), in: [first, second], now: now) == nil)
    }

    @Test func olderNamesAndExtensionsAreListed() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent(DataStore.nightPhotoFolderName(eventId: cena.id), isDirectory: true)
        let taken = start.addingTimeInterval(3600)
        let millis = Int64(taken.timeIntervalSince1970 * 1000)
        try write("\(millis)-AAAAAAAA.jpg", in: folder)
        try write("\(millis + 1)-BBBBBBBB.jpeg", in: folder)
        try write("\(millis + 2)-CCCCCCCC.HEIC", in: folder)
        try write("\(Int64(taken.timeIntervalSince1970))-DDDDDDDD.png", in: folder)
        try write("IMG_0042.jpeg", in: folder)
        try write("notes.txt", in: folder)
        try write(".hidden.jpg", in: folder)

        let listed = NightPhotoStore.assets(eventId: cena.id, root: root)

        #expect(listed.count == 5)
        let seconds = listed.first { $0.id.hasSuffix("DDDDDDDD.png") }
        #expect(abs((seconds?.timestamp ?? .distantPast).timeIntervalSince(taken)) < 1)
        #expect(listed.contains { $0.id.hasSuffix("IMG_0042.jpeg") })
        #expect(!listed.contains { $0.id.hasSuffix(".txt") })
    }

    @Test func anOlderNameMovedOutOfAnOrphanFolderKeepsItsTime() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let orphan = root.appendingPathComponent(orphanName, isDirectory: true)
        let photo = try write("IMG_0042.jpeg", in: orphan)
        let taken = start.addingTimeInterval(4 * 3600)
        try FileManager.default.setAttributes([.creationDate: taken, .modificationDate: taken], ofItemAtPath: photo.path)

        let report = NightPhotoRecovery.adopt(root: root, nights: [cena, today], now: now)

        #expect(report.adopted == 1)
        let listed = NightPhotoStore.assets(eventId: cena.id, root: root)
        #expect(listed.count == 1)
        #expect(abs((listed.first?.timestamp ?? .distantPast).timeIntervalSince(taken)) < 1)
    }

    @Test func aFailedCopyNeverLosesThePhoto() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let orphan = root.appendingPathComponent(orphanName, isDirectory: true)
        let photo = try write(NightPhotoStore.fileName(takenAt: start.addingTimeInterval(3600)), in: orphan)
        let bytes = try Data(contentsOf: photo)
        struct CopyFailed: Error {}

        // A copy that throws after writing part of the file.
        let throwing = NightPhotoRecovery.adopt(root: root, nights: [cena], now: now) { _, destination in
            try Data([1, 2, 3]).write(to: destination)
            throw CopyFailed()
        }
        // A copy that says it worked but wrote less than the photo.
        let short = NightPhotoRecovery.adopt(root: root, nights: [cena], now: now) { _, destination in
            try Data([1, 2, 3]).write(to: destination)
        }

        for report in [throwing, short] {
            #expect(report.adopted == 0)
            #expect(report.failedMoves == 1)
        }
        #expect(try Data(contentsOf: photo) == bytes)
        #expect(NightPhotoStore.assets(eventId: cena.id, root: root).isEmpty)

        // The next pass, with a working copy, still has the photo to move.
        let report = NightPhotoRecovery.adopt(root: root, nights: [cena], now: now)
        #expect(report.adopted == 1)
        #expect(NightPhotoStore.assets(eventId: cena.id, root: root).count == 1)
    }

    @Test func aPhotoAlreadyCopiedIsNotDuplicated() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let orphan = root.appendingPathComponent(orphanName, isDirectory: true)
        let folder = root.appendingPathComponent(DataStore.nightPhotoFolderName(eventId: cena.id), isDirectory: true)
        let fileName = NightPhotoStore.fileName(takenAt: start.addingTimeInterval(3600))
        let photo = try write(fileName, in: orphan)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: photo, to: folder.appendingPathComponent(fileName))

        let report = NightPhotoRecovery.adopt(root: root, nights: [cena], now: now)

        #expect(report.adopted == 1)
        #expect(!exists(photo))
        #expect(NightPhotoStore.assets(eventId: cena.id, root: root).count == 1)
    }

    @Test func aKnownNightsFolderIsLeftAlone() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent(DataStore.nightPhotoFolderName(eventId: today.id), isDirectory: true)
        // Taken during `cena`, but saved in a folder of a night this app knows.
        let photo = try write(NightPhotoStore.fileName(takenAt: start.addingTimeInterval(3600)), in: folder)

        let report = NightPhotoRecovery.adopt(root: root, nights: [cena, today], now: now)

        #expect(report.adopted == 0)
        #expect(report.knownFolders == 1)
        #expect(report.photosInKnownFolders == 1)
        #expect(exists(photo))
    }

    @Test func aPhotoLooseInTheRootGoesToItsNight() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = try write(NightPhotoStore.fileName(takenAt: start.addingTimeInterval(3600)), in: root)
        let notes = try write("notes.txt", in: root)

        let report = NightPhotoRecovery.adopt(root: root, nights: [cena], now: now)

        #expect(report.adopted == 1)
        #expect(!exists(photo))
        #expect(exists(notes))
        #expect(exists(root))
        #expect(NightPhotoStore.assets(eventId: cena.id, root: root).count == 1)
    }

    @Test func aCameraNameCarriesItsTime() {
        let taken = start.addingTimeInterval(1234.5)
        let name = NightPhotoStore.fileName(takenAt: taken, ext: "heic")
        #expect(name.hasSuffix(".heic"))
        #expect(abs((NightPhotoStore.timeInName(name) ?? .distantPast).timeIntervalSince(taken)) < 0.002)
        #expect(NightPhotoStore.timeInName("IMG_0042.jpeg") == nil)
        #expect(NightPhotoStore.timeInName("0-AAAAAAAA.jpg") == nil)
    }

    // MARK: - Helpers

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("NightPhotoRecoveryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @discardableResult
    private func write(_ name: String, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data((0..<256).map { UInt8($0) }).write(to: url)
        return url
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}
