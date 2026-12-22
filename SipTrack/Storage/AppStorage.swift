import Foundation
import CryptoKit

struct NightStoryState: Codable {
    var generatedAt: Date?
    var captions: [String: String] = [:]
    var excludedAssetIds: Set<String> = []
    /// What the saved video was made from (`ReelPlan.fingerprint`): it is made again once that changes.
    var videoKey: String?

    mutating func setCaption(_ text: String, for momentId: String) {
        let clean = String(text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(90))
        captions[momentId] = clean.isEmpty ? nil : clean
    }
}

// Stores all data as JSON files in the app's Documents folder.
final class DataStore {

    static let shared = DataStore()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    /// nil: the app's Documents folder. A test's own folder otherwise.
    private let directory: URL?

    /// Set while the app was started before the phone's first unlock after a restart
    /// and its files are still unread (`AppLifecycle.loadAfterUnlock`). Until then every
    /// load comes back empty, so what the app holds in memory is defaults: saving it
    /// would replace the real files (the profile, and the water and food logs that
    /// exist only on this phone) with them. Saves are skipped while it is set.
    var holdsWrites = false

    /// Told when a file could not be read whole: some of its records, or all of it, were left
    /// out. A copy of the file as it was is kept beside it first (`<key>.unreadable-<hash>.json`),
    /// so the next save does not lose them for good. Set by `AppContainer`.
    var reportUnreadable: (Unreadable) -> Void = { _ in }

    /// A file that did not read whole, for Monitoring: which one, and how many records were
    /// left out (nil: none could be read).
    struct Unreadable: Error, Equatable {
        let key: String
        let droppedRecords: Int?
    }

    private init() {
        directory = nil
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    /// A store over `directory`, never the app's own files. For tests.
    init(directory: URL) {
        self.directory = directory
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    private var containerURL: URL {
        directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private func url(key: String) -> URL {
        containerURL.appendingPathComponent("\(key).json")
    }

    /// A missing file is nil. A file that no longer decodes is nil too, after a copy of it is
    /// kept (`keepUnreadable`).
    private func load<T: Codable>(_ type: T.Type, key: String) -> T? {
        guard let data = try? Data(contentsOf: url(key: key)) else { return nil }
        do {
            return try decoder.decode(type, from: data)
        } catch {
            keepUnreadable(data, key: key, dropped: nil)
            return nil
        }
    }

    /// A list read one record at a time: a record that no longer decodes (a field a newer
    /// version wrote, a file cut short) is left out on its own, not the whole list with it.
    /// Records kept aside earlier that read now (an update taught the app a new field) come back
    /// on their own (`recoverUnreadable`).
    private func loadList<Element: Codable & Identifiable>(_ type: Element.Type, key: String) -> [Element] {
        var kept: [Element] = []
        if let data = try? Data(contentsOf: url(key: key)) {
            if let records = try? decoder.decode([Lossy<Element>].self, from: data) {
                kept = records.compactMap(\.value)
                if kept.count < records.count { keepUnreadable(data, key: key, dropped: records.count - kept.count) }
            } else {
                keepUnreadable(data, key: key, dropped: nil)
            }
        }
        return recoverUnreadable(into: kept, key: key)
    }

    /// The records of `key`'s kept copies that read now and `list` lacks join it, and leave the
    /// copy: it holds only what still does not read, and goes once empty. The list is saved first,
    /// so a record is never in neither. Nothing happens while writes are held.
    private func recoverUnreadable<Element: Codable & Identifiable>(into list: [Element], key: String) -> [Element] {
        guard !holdsWrites else { return list }
        var list = list
        for copy in unreadableCopies() where copy.lastPathComponent.hasPrefix(key + Self.unreadableMarker) {
            guard let data = try? Data(contentsOf: copy),
                  let raw = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { continue }
            var unread: [Any] = []
            for item in raw {
                let record = (try? JSONSerialization.data(withJSONObject: item)).flatMap { try? decoder.decode(Element.self, from: $0) }
                if let record { if !list.contains(where: { $0.id == record.id }) { list.append(record) } } else { unread.append(item) }
            }
            guard unread.count < raw.count else { continue }
            save(list, key: key)
            if unread.isEmpty { try? FileManager.default.removeItem(at: copy) }
            else { try? JSONSerialization.data(withJSONObject: unread).write(to: copy, options: .atomic) }
        }
        return list
    }

    /// Keeps a copy of a file that did not read whole beside it, once per content, and reports
    /// it. Every load reads the file again, so the same content is copied and reported once.
    private func keepUnreadable(_ data: Data, key: String, dropped: Int?) {
        let copy = containerURL.appendingPathComponent(
            "\(key)\(Self.unreadableMarker)\(Self.sha256Hex(data).prefix(12)).json")
        guard !FileManager.default.fileExists(atPath: copy.path) else { return }
        try? data.write(to: copy, options: .atomic)
        reportUnreadable(Unreadable(key: key, droppedRecords: dropped))
    }

    private static let unreadableMarker = ".unreadable-"

    /// The copies `keepUnreadable` kept, for a test or a support request.
    func unreadableCopies() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: containerURL, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.contains(Self.unreadableMarker) }
    }

    /// Reads the list at `key`, changes it and saves it.
    private func edit<Element: Codable & Identifiable>(_ type: Element.Type, _ key: String, _ change: (inout [Element]) -> Void) {
        var list = loadList(type, key: key)
        change(&list)
        save(list, key: key)
    }

    private func save<T: Codable>(_ value: T, key: String) {
        guard !holdsWrites else { return }
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url(key: key), options: .atomic)
    }

    // MARK: - Events

    func loadEvents() -> [NightEvent] {
        loadList(NightEvent.self, key: "siptrack_events")
    }

    func saveEvents(_ events: [NightEvent]) {
        save(events, key: "siptrack_events")
    }

    func createEvent(name: String?, drivingMode: Bool, bacLimit: Double?, userId: String?, startTime: Date = Date()) -> NightEvent {
        var events = loadEvents()
        let event = NightEvent(
            id: generateId(),
            userId: userId,
            name: name,
            startTime: startTime,
            endTime: nil,
            drivingMode: drivingMode,
            bacLimit: bacLimit,
            notes: nil,
            createdAt: Date()
        )
        events.append(event)
        saveEvents(events)
        return event
    }

    func updateEvent(_ event: NightEvent) { edit(NightEvent.self, "siptrack_events") { $0.replace(event) } }

    func deleteEvent(_ id: String) {
        edit(NightEvent.self, "siptrack_events") { $0.removeAll { $0.id == id } }
        var stories = load([String: NightStoryState].self, key: "siptrack_night_stories") ?? [:]
        if stories.removeValue(forKey: id) != nil { saveNightStories(stories) }
        if let video = savedNightStoryVideo(eventId: id) {
            try? FileManager.default.removeItem(at: video)
        }
        try? FileManager.default.removeItem(at: nightPhotoFolder(eventId: id))
        // Cascade-delete entries and water
        edit(DrinkEntry.self, "siptrack_entries") { $0.removeAll { $0.eventId == id } }
        edit(WaterEntry.self, "siptrack_water") { $0.removeAll { $0.eventId == id } }
        edit(FoodEntry.self, "siptrack_food") { $0.removeAll { $0.eventId == id } }
        // Forget that its ceiling haptic fired, or that file only ever grows. Written
        // only when the id is there, so a night that never fired creates nothing.
        var crossed = loadCeilingCrossedEventIds()
        if crossed.remove(id) != nil { saveCeilingCrossedEventIds(crossed) }
    }

    // MARK: - Cloud ledger

    /// Which nights and drinks the account holds, and which changes are on their way (`CloudLedger`).
    func loadCloudLedger() -> CloudLedger {
        load(CloudLedger.self, key: "siptrack_cloud_ledger") ?? CloudLedger()
    }

    func saveCloudLedger(_ ledger: CloudLedger) {
        save(ledger, key: "siptrack_cloud_ledger")
    }

    // MARK: - Drink Entries

    func loadEntries() -> [DrinkEntry] {
        loadList(DrinkEntry.self, key: "siptrack_entries")
    }

    func saveEntries(_ entries: [DrinkEntry]) {
        save(entries, key: "siptrack_entries")
    }

    func addEntry(_ entry: DrinkEntry) { edit(DrinkEntry.self, "siptrack_entries") { $0.append(entry) } }

    func updateEntry(_ entry: DrinkEntry) { edit(DrinkEntry.self, "siptrack_entries") { $0.replace(entry) } }

    func deleteEntry(_ id: String) { edit(DrinkEntry.self, "siptrack_entries") { $0.removeAll { $0.id == id } } }

    // MARK: - Water Entries

    func loadWaterEntries() -> [WaterEntry] {
        loadList(WaterEntry.self, key: "siptrack_water")
    }

    func saveWaterEntries(_ entries: [WaterEntry]) {
        save(entries, key: "siptrack_water")
    }

    func addWaterEntry(_ entry: WaterEntry) { edit(WaterEntry.self, "siptrack_water") { $0.append(entry) } }

    func deleteWaterEntry(_ id: String) { edit(WaterEntry.self, "siptrack_water") { $0.removeAll { $0.id == id } } }

    // MARK: - Food Entries

    func loadFoodEntries() -> [FoodEntry] {
        loadList(FoodEntry.self, key: "siptrack_food")
    }

    func saveFoodEntries(_ entries: [FoodEntry]) {
        save(entries, key: "siptrack_food")
    }

    func addFoodEntry(_ entry: FoodEntry) { edit(FoodEntry.self, "siptrack_food") { $0.append(entry) } }

    func deleteFoodEntry(_ id: String) { edit(FoodEntry.self, "siptrack_food") { $0.removeAll { $0.id == id } } }

    // MARK: - Drink Types

    func loadCustomDrinkTypes() -> [DrinkType] {
        loadList(DrinkType.self, key: "siptrack_drink_types")
    }

    func saveCustomDrinkTypes(_ types: [DrinkType]) {
        save(types, key: "siptrack_drink_types")
    }

    // MARK: - User Profile

    func loadUserProfile() -> UserProfile {
        load(UserProfile.self, key: "siptrack_profile") ?? UserProfile()
    }

    func saveUserProfile(_ profile: UserProfile) {
        save(profile, key: "siptrack_profile")
    }

    // MARK: - Challenges

    func loadChallenges() -> [Challenge] {
        loadList(Challenge.self, key: "siptrack_challenges")
    }

    func saveChallenges(_ challenges: [Challenge]) {
        save(challenges, key: "siptrack_challenges")
    }

    // MARK: - Coach Reports

    func loadCoachReports() -> [CoachReport] {
        loadList(CoachReport.self, key: "siptrack_coach_reports")
    }

    func saveCoachReports(_ reports: [CoachReport]) {
        save(reports, key: "siptrack_coach_reports")
    }

    // MARK: - Night Recoveries

    func loadNightRecoveries() -> [NightRecovery] {
        loadList(NightRecovery.self, key: "siptrack_night_recoveries")
    }

    func saveNightRecoveries(_ recoveries: [NightRecovery]) {
        save(recoveries, key: "siptrack_night_recoveries")
    }

    // MARK: - Morning plans

    // This file is also compiled into the Watch app, which doesn't have
    // MorningRecord, so the plans are iPhone only.
    #if os(iOS)
    /// Each night's morning plan, keyed by event id.
    func loadMorningPlans() -> [String: MorningRecord] {
        load([String: MorningRecord].self, key: "siptrack_morning_plans") ?? [:]
    }

    func saveMorningPlans(_ plans: [String: MorningRecord]) {
        save(plans, key: "siptrack_morning_plans")
    }
    #endif

    // MARK: - Ceiling Crossings

    // Ids of the nights whose ceiling-crossed haptic has already played, so it
    // fires once per night even across a force-quit. Local only: it is not synced
    // and deliberately not a field on NightEvent, whose shape is the Firestore
    // document.

    func loadCeilingCrossedEventIds() -> Set<String> {
        load(Set<String>.self, key: "siptrack_ceiling_crossed") ?? []
    }

    func saveCeilingCrossedEventIds(_ ids: Set<String>) {
        save(ids, key: "siptrack_ceiling_crossed")
    }

    // MARK: - Local night stories

    func loadNightStoryState(eventId: String) -> NightStoryState {
        let states = load([String: NightStoryState].self, key: "siptrack_night_stories")
        return states?[eventId] ?? NightStoryState()
    }

    func saveNightStoryState(_ state: NightStoryState, eventId: String) {
        var states = load([String: NightStoryState].self, key: "siptrack_night_stories") ?? [:]
        states[eventId] = state
        saveNightStories(states)
    }

    func savedNightStoryVideo(eventId: String) -> URL? {
        let video = nightStoryVideoURL(eventId: eventId)
        return FileManager.default.fileExists(atPath: video.path) ? video : nil
    }

    func saveNightStoryVideo(from source: URL, eventId: String) throws -> URL {
        guard loadEvents().contains(where: { $0.id == eventId }) else { throw CocoaError(.fileNoSuchFile) }
        let files = FileManager.default
        var folder = nightStoryVideoFolder
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)

        let video = nightStoryVideoURL(eventId: eventId)
        if files.fileExists(atPath: video.path) {
            return try files.replaceItemAt(video, withItemAt: source) ?? video
        }
        try files.moveItem(at: source, to: video)
        return video
    }

    /// Where the night photos and the story videos live: Application Support, or a
    /// test's own folder.
    private var mediaContainerURL: URL {
        directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// The night photos' layout, kept here because the Watch app compiles this file and
    /// not `NightPhotoStore`: `<container>/Night Photos/<folder name>/`, one folder a night.
    nonisolated static func nightPhotosRoot(in container: URL) -> URL {
        container.appendingPathComponent("Night Photos", isDirectory: true)
    }

    /// A night's photo folder: the first 32 hex digits of the SHA-256 of its id.
    nonisolated static func nightPhotoFolderName(eventId: String) -> String {
        String(sha256Hex(eventId).prefix(32))
    }

    private nonisolated static func sha256Hex(_ text: String) -> String {
        sha256Hex(Data(text.utf8))
    }

    private nonisolated static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The folder of one night's photos. Not private so that a test can put a file in it.
    func nightPhotoFolder(eventId: String) -> URL {
        nightPhotosRoot.appendingPathComponent(Self.nightPhotoFolderName(eventId: eventId), isDirectory: true)
    }

    /// Where every night's photos are: the camera's folder, or a test's own.
    var nightPhotosRoot: URL { Self.nightPhotosRoot(in: mediaContainerURL) }

    private var nightStoryVideoFolder: URL {
        mediaContainerURL.appendingPathComponent("Night Story Videos", isDirectory: true)
    }

    private func nightStoryVideoURL(eventId: String) -> URL {
        nightStoryVideoFolder.appendingPathComponent("\(Self.sha256Hex(eventId)).mp4")
    }

    private func saveNightStories(_ states: [String: NightStoryState]) {
        guard !holdsWrites else { return }
        var file = url(key: "siptrack_night_stories")
        do {
            try encoder.encode(states).write(to: file, options: .atomic)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try file.setResourceValues(values)
        } catch {
            NSLog("Could not persist local night story state: %@", error.localizedDescription)
        }
    }

    // MARK: - Data Management

    /// What a sign-out removes from this phone.
    ///
    /// The photos of a night stay. They exist on this phone only, so the nights that
    /// come back from the cloud at the next sign-in would come back without them. So
    /// does each story's own state (`siptrack_night_stories`: its captions and the
    /// photos left out of it), or a photo taken out of a story would be back in it.
    /// Both are keyed by the night's id, and a night is only ever loaded for the
    /// account that owns it, so another account on this phone never sees them.
    ///
    /// The rendered story videos go: they are made again from the photos, and they
    /// are the largest files. `deleteNightMedia()` removes what this keeps.
    func clearForSignOut() {
        let keys = ["siptrack_events","siptrack_entries","siptrack_water","siptrack_drink_types","siptrack_challenges","siptrack_profile","siptrack_coach_reports","siptrack_night_recoveries","siptrack_morning_plans","siptrack_morning_allowance","siptrack_food","siptrack_ceiling_crossed","siptrack_cloud_ledger"]
        for key in keys {
            try? FileManager.default.removeItem(at: url(key: key))
        }
        // The account's records kept from files that did not read whole go with it.
        for copy in unreadableCopies() {
            try? FileManager.default.removeItem(at: copy)
        }
        try? FileManager.default.removeItem(at: nightStoryVideoFolder)
    }

    /// Every night's photos, story state and story video. For a deleted account:
    /// a sign-out keeps the photos (`clearForSignOut()`).
    func deleteNightMedia() {
        try? FileManager.default.removeItem(at: url(key: "siptrack_night_stories"))
        try? FileManager.default.removeItem(at: nightStoryVideoFolder)
        try? FileManager.default.removeItem(at: Self.nightPhotosRoot(in: mediaContainerURL))
    }
}

private extension Array where Element: Identifiable {
    /// Puts `record` in place of the one with its id, if there is one.
    mutating func replace(_ record: Element) {
        if let i = firstIndex(where: { $0.id == record.id }) { self[i] = record }
    }
}

/// One record of a list, or nil when it no longer decodes, so the rest still read.
private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
