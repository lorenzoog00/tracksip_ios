import Foundation
import Testing
@testable import siptrack

/// Help → "Photos on this phone": the folder survey reads what is on disk without changing
/// it, the last search is kept between launches, the folder goes back into the iCloud
/// backup, and the page's words say what was found.
@MainActor
struct NightPhotoSurveyTests {
    /// Sat 12 Dec 2026, 20:00 UTC.
    nonisolated private static let start = Date(timeIntervalSince1970: 1_797_105_600)
    private let cena = NightPhotoRecovery.Night(id: "1797105600000-CENA0001", start: Self.start,
                                                end: Self.start.addingTimeInterval(5 * 3600))
    private let empty = NightPhotoRecovery.Night(id: "1797537600000-EMPTY001",
                                                 start: Self.start.addingTimeInterval(5 * 86400), end: nil)
    private let orphanName = "0123456789abcdef0123456789abcdef"

    // MARK: Survey

    @Test func eachFolderIsCountedAndMatchedToItsNight() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let cenaFolder = root.appendingPathComponent(DataStore.nightPhotoFolderName(eventId: cena.id))
        let orphan = root.appendingPathComponent(orphanName)
        let first = Self.start.addingTimeInterval(3600)
        let last = Self.start.addingTimeInterval(2 * 3600)
        try write(NightPhotoStore.fileName(takenAt: first), in: cenaFolder)
        try write(NightPhotoStore.fileName(takenAt: last), in: cenaFolder)
        try write("notes.txt", in: cenaFolder)
        try write(".DS_Store", in: cenaFolder)
        let orphanTaken = Self.start.addingTimeInterval(-3 * 86400)
        try write(NightPhotoStore.fileName(takenAt: orphanTaken), in: orphan)
        let before = try listing(root)

        let survey = NightPhotoSurvey.survey(root: root, nights: [cena, empty])

        #expect(survey.rootExists)
        #expect(survey.photos == 3)
        #expect(survey.nightsWithPhotos == 2)
        #expect(survey.folders.count == 2)
        let known = try #require(survey.folders.first { $0.nightId == cena.id })
        #expect(known.name == DataStore.nightPhotoFolderName(eventId: cena.id))
        #expect(known.photos == 2)
        #expect(known.otherFiles == 1)
        #expect(known.nightStart == Self.start)
        #expect(abs((known.newest ?? .distantPast).timeIntervalSince(last)) < 0.01)
        let unknown = try #require(survey.folders.first { $0.name == orphanName })
        #expect(unknown.nightId == nil)
        #expect(unknown.photos == 1)
        // Newest first.
        #expect(survey.folders.first?.nightId == cena.id)
        #expect(abs((survey.newest ?? .distantPast).timeIntervalSince(last)) < 0.01)
        // Read only.
        #expect(try listing(root) == before)
    }

    @Test func photosLooseInTheRootShowAsTheirOwnEntry() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(NightPhotoStore.fileName(takenAt: Self.start), in: root)

        let survey = NightPhotoSurvey.survey(root: root, nights: [cena])

        #expect(survey.photos == 1)
        #expect(survey.nightsWithPhotos == 0)
        #expect(survey.folders.count == 1)
        #expect(survey.folders.first?.isRoot == true)
        #expect(PhotoStorageCopy.folderTitle(try #require(survey.folders.first)) == "Loose in the photos folder")
    }

    @Test func noFolderMeansNoPhotos() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("NightPhotoSurveyTests-missing-\(UUID().uuidString)", isDirectory: true)

        let survey = NightPhotoSurvey.survey(root: root, nights: [cena])

        #expect(!survey.rootExists)
        #expect(survey.photos == 0)
        #expect(survey.folders.isEmpty)
        #expect(survey.excludedFromBackup == nil)
        #expect(PhotoStorageCopy.rowSubtitle(survey) == "No photos")
        #expect(PhotoStorageCopy.overview(survey).first { $0.title == "In iCloud backup" }?.value == "No folder")
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    // MARK: Backup

    @Test func aFolderLeftOutOfTheBackupGoesBackIn() throws {
        var root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        #expect(NightPhotoSurvey.survey(root: root, nights: []).excludedFromBackup == true)

        NightPhotoStore.includeInBackup(root: root)

        root.removeAllCachedResourceValues()
        #expect(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == false)
        let survey = NightPhotoSurvey.survey(root: root, nights: [])
        #expect(survey.excludedFromBackup == false)
        #expect(PhotoStorageCopy.overview(survey).first { $0.title == "In iCloud backup" }?.value == "Yes")
    }

    @Test func includingAMissingFolderCreatesNothing() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("NightPhotoSurveyTests-missing-\(UUID().uuidString)", isDirectory: true)

        NightPhotoStore.includeInBackup(root: root)

        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    // MARK: Last search

    @Test func theLastSearchIsKeptBetweenLaunches() throws {
        let defaults = try #require(UserDefaults(suiteName: "NightPhotoSurveyTests-\(UUID().uuidString)"))
        #expect(NightPhotoRecovery.lastSearch(in: defaults) == nil)

        NightPhotoRecovery.saveLastSearch(Self.sampleSearch, to: defaults)

        #expect(NightPhotoRecovery.lastSearch(in: defaults) == Self.sampleSearch)
    }

    // MARK: Words

    @Test func theHelpRowSaysHowManyPhotosAndNights() {
        #expect(PhotoStorageCopy.rowSubtitle(nil) == "Checking…")
        let subtitle = PhotoStorageCopy.rowSubtitle(Self.sampleSurvey)
        #expect(subtitle.hasPrefix("7 photos in 2 nights · last "))
    }

    @Test func foldersSayTheirNightOrThatTheyHaveNone() throws {
        let known = try #require(Self.sampleSurvey.folders.first { $0.nightId != nil })
        let unknown = try #require(Self.sampleSurvey.folders.first { $0.nightId == nil })
        #expect(PhotoStorageCopy.folderTitle(unknown) == "No known night")
        #expect(PhotoStorageCopy.folderTitle(known) != "No known night")
        #expect(PhotoStorageCopy.folderDetail(unknown).hasPrefix("1 photo · last "))
        #expect(PhotoStorageCopy.folderDetail(unknown).hasSuffix(orphanName))
        #expect(PhotoStorageCopy.folderDetail(known).hasPrefix("6 photos · 1 other file · last "))
    }

    @Test func theSearchSaysWhatItFoundAndWhy() {
        #expect(PhotoStorageCopy.searchLines(nil).map(\.title) == ["Not run yet"])
        let lines = Dictionary(uniqueKeysWithValues: PhotoStorageCopy.searchLines(Self.sampleSearch)
            .map { ($0.title, $0.value) })
        #expect(lines["Nights known"] == "12")
        #expect(lines["Nights loaded from the cloud"] == "Not yet")
        #expect(lines["Photos found elsewhere"] == "3")
        #expect(lines["Moved to their night"] == "2")
        #expect(lines["Left: taken in no night"] == "1")
        #expect(lines["Moves that failed"] == "0")
    }

    @Test func theCopiedReportHoldsEveryFolderAndTheSearch() {
        let report = PhotoStorageCopy.report(survey: Self.sampleSurvey, search: Self.sampleSearch, version: "1.0.32 (1)")
        #expect(report.hasPrefix("Photos on this phone (1.0.32 (1))\n"))
        #expect(report.contains("Photos: 7"))
        #expect(report.contains("Folders of no known night: 1"))
        #expect(report.contains("- No known night: 1 photo"))
        #expect(report.contains(orphanName))
        #expect(report.contains("Moved to their night: 2"))
    }

    // MARK: Samples (also drawn by SettingsScreenshotTests)

    nonisolated static var sampleSurvey: NightPhotoSurvey.Result {
        NightPhotoSurvey.Result(rootExists: true, excludedFromBackup: false, folders: [
            .init(name: DataStore.nightPhotoFolderName(eventId: "1797105600000-CENA0001"), photos: 6, otherFiles: 1,
                  newest: start.addingTimeInterval(3 * 3600), nightId: "1797105600000-CENA0001",
                  nightStart: start, isRoot: false),
            .init(name: "0123456789abcdef0123456789abcdef", photos: 1, otherFiles: 0,
                  newest: start.addingTimeInterval(-3 * 86400), nightId: nil, nightStart: nil, isRoot: false),
        ])
    }

    nonisolated static var sampleSearch: NightPhotoRecovery.LastSearch {
        var report = NightPhotoRecovery.Report()
        report.folders = 4
        report.knownFolders = 3
        report.photosInKnownFolders = 6
        report.orphanFolders = 1
        report.orphanPhotos = 3
        report.adopted = 2
        report.adoptedFromFolders = 1
        report.leftInPlace = 1
        return NightPhotoRecovery.LastSearch(at: start.addingTimeInterval(6 * 86400), nights: 12,
                                             hadCloudNights: false, report: report)
    }

    // MARK: Helpers

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("NightPhotoSurveyTests-\(UUID().uuidString)", isDirectory: true)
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

    /// Every path under the root, to show nothing moved.
    private func listing(_ root: URL) throws -> [String] {
        (FileManager.default.subpaths(atPath: root.path) ?? []).sorted()
    }
}
