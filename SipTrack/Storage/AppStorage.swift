import Foundation
import CryptoKit

struct NightStoryState: Codable {
    var generatedAt: Date?
    var captions: [String: String] = [:]
    var excludedAssetIds: Set<String> = []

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
    /// and its files are still unread (`AppState.loadAfterUnlock`). Until then every
    /// load comes back empty, so what the app holds in memory is defaults: saving it
    /// would replace the real files (the profile, and the water and food logs that
    /// exist only on this phone) with them. Saves are skipped while it is set.
    var holdsWrites = false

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

    private func load<T: Codable>(_ type: T.Type, key: String) -> T? {
        guard let data = try? Data(contentsOf: url(key: key)) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    private func save<T: Codable>(_ value: T, key: String) {
        guard !holdsWrites else { return }
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url(key: key), options: .atomic)
    }

    // MARK: - Events

    func loadEvents() -> [NightEvent] {
        load([NightEvent].self, key: "siptrack_events") ?? []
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

    func updateEvent(_ event: NightEvent) {
        var events = loadEvents()
        if let idx = events.firstIndex(where: { $0.id == event.id }) {
            events[idx] = event
        }
        saveEvents(events)
    }

    func deleteEvent(_ id: String) {
        var events = loadEvents()
        events.removeAll { $0.id == id }
        saveEvents(events)
        var stories = load([String: NightStoryState].self, key: "siptrack_night_stories") ?? [:]
        if stories.removeValue(forKey: id) != nil { saveNightStories(stories) }
        if let video = savedNightStoryVideo(eventId: id) {
            try? FileManager.default.removeItem(at: video)
        }
        try? FileManager.default.removeItem(at: nightPhotoFolder(eventId: id))
        // Cascade-delete entries and water
        var entries = loadEntries()
        entries.removeAll { $0.eventId == id }
        saveEntries(entries)
        var water = loadWaterEntries()
        water.removeAll { $0.eventId == id }
        saveWaterEntries(water)
        var food = loadFoodEntries()
        food.removeAll { $0.eventId == id }
        saveFoodEntries(food)
        // Forget that its ceiling haptic fired, or that file only ever grows. Written
        // only when the id is there, so a night that never fired creates nothing.
        var crossed = loadCeilingCrossedEventIds()
        if crossed.remove(id) != nil { saveCeilingCrossedEventIds(crossed) }
    }

    // MARK: - Drink Entries

    func loadEntries() -> [DrinkEntry] {
        load([DrinkEntry].self, key: "siptrack_entries") ?? []
    }

    func saveEntries(_ entries: [DrinkEntry]) {
        save(entries, key: "siptrack_entries")
    }

    func addEntry(_ entry: DrinkEntry) {
        var entries = loadEntries()
        entries.append(entry)
        saveEntries(entries)
    }

    func updateEntry(_ entry: DrinkEntry) {
        var entries = loadEntries()
        if let idx = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[idx] = entry
        }
        saveEntries(entries)
    }

    func deleteEntry(_ id: String) {
        var entries = loadEntries()
        entries.removeAll { $0.id == id }
        saveEntries(entries)
    }

    // MARK: - Water Entries

    func loadWaterEntries() -> [WaterEntry] {
        load([WaterEntry].self, key: "siptrack_water") ?? []
    }

    func saveWaterEntries(_ entries: [WaterEntry]) {
        save(entries, key: "siptrack_water")
    }

    func addWaterEntry(_ entry: WaterEntry) {
        var entries = loadWaterEntries()
        entries.append(entry)
        saveWaterEntries(entries)
    }

    func deleteWaterEntry(_ id: String) {
        var entries = loadWaterEntries()
        entries.removeAll { $0.id == id }
        saveWaterEntries(entries)
    }

    // MARK: - Food Entries

    func loadFoodEntries() -> [FoodEntry] {
        load([FoodEntry].self, key: "siptrack_food") ?? []
    }

    func saveFoodEntries(_ entries: [FoodEntry]) {
        save(entries, key: "siptrack_food")
    }

    func addFoodEntry(_ entry: FoodEntry) {
        var entries = loadFoodEntries()
        entries.append(entry)
        saveFoodEntries(entries)
    }

    func deleteFoodEntry(_ id: String) {
        var entries = loadFoodEntries()
        entries.removeAll { $0.id == id }
        saveFoodEntries(entries)
    }

    // MARK: - Drink Types

    func loadCustomDrinkTypes() -> [DrinkType] {
        load([DrinkType].self, key: "siptrack_drink_types") ?? []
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
        load([Challenge].self, key: "siptrack_challenges") ?? []
    }

    func saveChallenges(_ challenges: [Challenge]) {
        save(challenges, key: "siptrack_challenges")
    }

    // MARK: - Coach Reports

    func loadCoachReports() -> [CoachReport] {
        load([CoachReport].self, key: "siptrack_coach_reports") ?? []
    }

    func saveCoachReports(_ reports: [CoachReport]) {
        save(reports, key: "siptrack_coach_reports")
    }

    // MARK: - Night Recoveries

    func loadNightRecoveries() -> [NightRecovery] {
        load([NightRecovery].self, key: "siptrack_night_recoveries") ?? []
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
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The folder of one night's photos. Not private so that a test can put a file in it.
    func nightPhotoFolder(eventId: String) -> URL {
        Self.nightPhotosRoot(in: mediaContainerURL).appendingPathComponent(Self.nightPhotoFolderName(eventId: eventId), isDirectory: true)
    }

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

    func pruneOldEvents(olderThan cutoff: Date) {
        let events = loadEvents()
        let toDelete = events.filter { $0.endTime != nil && $0.endTime! < cutoff }
        for event in toDelete { deleteEvent(event.id) }
    }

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
        let keys = ["siptrack_events","siptrack_entries","siptrack_water","siptrack_drink_types","siptrack_challenges","siptrack_profile","siptrack_coach_reports","siptrack_night_recoveries","siptrack_morning_plans","siptrack_morning_allowance","siptrack_food","siptrack_ceiling_crossed"]
        for key in keys {
            try? FileManager.default.removeItem(at: url(key: key))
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
