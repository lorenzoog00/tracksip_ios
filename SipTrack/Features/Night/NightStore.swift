import Foundation
import Observation

/// Where the night's logs are kept on the phone: `DataStore` in the app, a store over a
/// test's own folder in the tests.
protocol NightStorage: AnyObject {
    func loadEvents() -> [NightEvent]
    func saveEvents(_ events: [NightEvent])
    func createEvent(name: String?, drivingMode: Bool, bacLimit: Double?, userId: String?, startTime: Date) -> NightEvent
    func updateEvent(_ event: NightEvent)
    func deleteEvent(_ id: String)
    func loadEntries() -> [DrinkEntry]
    func saveEntries(_ entries: [DrinkEntry])
    func addEntry(_ entry: DrinkEntry)
    func updateEntry(_ entry: DrinkEntry)
    func deleteEntry(_ id: String)
    func loadWaterEntries() -> [WaterEntry]
    func addWaterEntry(_ entry: WaterEntry)
    func deleteWaterEntry(_ id: String)
    func loadFoodEntries() -> [FoodEntry]
    func addFoodEntry(_ entry: FoodEntry)
    func deleteFoodEntry(_ id: String)
}

extension DataStore: NightStorage {}

/// What the nights are read with, from the stores that own it: who is signed in, their
/// profile and the drinks they can log. Read when asked, so a change there shows at once.
struct NightSources {
    var uid: () -> String? = { nil }
    var profile: () -> UserProfile = { UserProfile() }
    var drinkTypes: () -> [DrinkType] = { DrinkType.presets }
}

/// Every night, its drinks, water and food, and the "Undo" offered for 5 seconds after a
/// drink or a glass of water. It keeps them in memory and on the phone and answers what they
/// add up to (`NightStore+Reading`), and nothing else: the effects of a change (haptics,
/// warnings, the lock screen, the cloud, the Watch, friends, reminders) are `AppState`'s,
/// which calls in here for the data and then runs them in order.
@MainActor
@Observable
final class NightStore {
    /// Every night on this phone, of every account that used it since the last sign-out.
    var events: [NightEvent] = []
    var entries: [DrinkEntry] = []
    var waterEntries: [WaterEntry] = []
    var foodEntries: [FoodEntry] = []
    /// The last drink logged, while its "Undo" is up.
    let drinkUndo: UndoOffer<DrinkEntry>
    /// The last glass of water logged, while its "Undo" is up.
    let waterUndo: UndoOffer<WaterEntry>
    /// Bumped when a photo is saved from outside the night screen (the lock-screen
    /// camera), so an open night screen recounts its photos.
    var photoRevision = 0

    @ObservationIgnored var sources = NightSources()
    private let storage: NightStorage

    init(storage: NightStorage) {
        self.storage = storage
        drinkUndo = UndoOffer()
        waterUndo = UndoOffer()
    }

    // MARK: - Loading

    /// Reads every night and its logs from the phone.
    func load() {
        events       = storage.loadEvents()
        entries      = storage.loadEntries()
        waterEntries = storage.loadWaterEntries()
        foodEntries  = storage.loadFoodEntries()
    }

    /// Forgets every night and log in memory. The files are the caller's to clear.
    func clear() {
        events = []; entries = []; waterEntries = []; foodEntries = []
    }

    /// Adds the nights another device started that this phone does not have yet. A night
    /// already here keeps this phone's copy, except incognito: once another device turned it
    /// on, this one stops sharing that night too. True when a night here became incognito.
    @discardableResult
    func mergeCloudEvents(_ cloud: [NightEvent]) -> Bool {
        let localIds = Set(events.map(\.id))
        let new = cloud.filter { !localIds.contains($0.id) }
        let cloudIncognito = Dictionary(cloud.map { ($0.id, $0.incognito) }, uniquingKeysWith: { first, _ in first })
        var merged = events
        var incognitoChanged = false
        for i in merged.indices {
            guard let cloud = cloudIncognito[merged[i].id] else { continue }
            let incognito = Self.mergedIncognito(local: merged[i].incognito, cloud: cloud)
            if incognito != merged[i].incognito {
                merged[i].incognito = incognito
                incognitoChanged = true
            }
        }
        if incognitoChanged || !new.isEmpty {
            events = merged + new
            storage.saveEvents(events)
        }
        return incognitoChanged
    }

    /// Incognito is sticky across devices: a night incognito in the cloud stays
    /// incognito locally, whatever this device last knew.
    nonisolated static func mergedIncognito(local: Bool?, cloud: Bool?) -> Bool? {
        cloud == true ? true : local
    }

    /// Adds the drinks another device logged that this phone does not have yet.
    func mergeCloudEntries(_ cloud: [DrinkEntry]) {
        let localIds = Set(entries.map { $0.id })
        let new = cloud.filter { !localIds.contains($0.id) }
        guard !new.isEmpty else { return }
        entries.append(contentsOf: new)
        storage.saveEntries(entries)
    }

    // MARK: - Nights

    /// Starts a night and saves it, with what `configure` sets on it before it is saved again.
    func createEvent(
        name: String?, drivingMode: Bool, bacLimit: Double?, userId: String?, startTime: Date,
        configure: (inout NightEvent) -> Void
    ) -> NightEvent {
        var event = storage.createEvent(name: name, drivingMode: drivingMode, bacLimit: bacLimit,
                                        userId: userId, startTime: startTime)
        configure(&event)
        storage.updateEvent(event)
        events.append(event)
        return event
    }

    /// Changes a night and saves it. The night as it is now, or nil when there is no such night.
    func updateEvent(id: String, mutate: (inout NightEvent) -> Void) -> NightEvent? {
        guard let idx = events.firstIndex(where: { $0.id == id }) else { return nil }
        mutate(&events[idx])
        storage.updateEvent(events[idx])
        return events[idx]
    }

    /// Removes a night with its logs, in memory and on the phone (the storage removes the
    /// night's logs, story and photos with it).
    func deleteEvent(_ id: String) {
        storage.deleteEvent(id)
        events.removeAll { $0.id == id }
        entries.removeAll { $0.eventId == id }
        waterEntries.removeAll { $0.eventId == id }
        foodEntries.removeAll { $0.eventId == id }
    }

    // MARK: - One night

    /// The night's own logs, for its calculations.
    func log(for event: NightEvent) -> NightLog {
        NightLog(event: event, entries: drinks(on: event.id), water: water(on: event.id), food: food(on: event.id))
    }

    func drinks(on eventId: String) -> [DrinkEntry] { entries.filter { $0.eventId == eventId } }
    func water(on eventId: String) -> [WaterEntry] { waterEntries.filter { $0.eventId == eventId } }
    func food(on eventId: String) -> [FoodEntry] { foodEntries.filter { $0.eventId == eventId } }

    /// When each drink, glass of water and food of the night was logged.
    func logTimes(on eventId: String) -> [Date] {
        drinks(on: eventId).map(\.timestamp) + water(on: eventId).map(\.timestamp) + food(on: eventId).map(\.timestamp)
    }

    // MARK: - Drinks

    /// Logs a drink now, and saves it.
    func addDrink(
        eventId: String, drinkTypeId: String, quantity: Int, comment: String?,
        volumeOverride: Double?, abvOverride: Double?, servingSizeLabel: String?
    ) -> DrinkEntry {
        let entry = DrinkEntry(
            id: generateId(),
            eventId: eventId,
            drinkTypeId: drinkTypeId,
            timestamp: Date(),
            quantity: quantity,
            comment: comment,
            volumeOverrideMl: volumeOverride,
            abvOverride: abvOverride,
            servingSizeLabel: servingSizeLabel
        )
        storage.addEntry(entry)
        entries.append(entry)
        return entry
    }

    func updateDrink(_ entry: DrinkEntry) {
        storage.updateEntry(entry)
        if let idx = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[idx] = entry
        }
    }

    /// Puts a removed drink back as it was. False when it is already here.
    func restoreDrink(_ entry: DrinkEntry) -> Bool { restore(entry, in: \.entries, save: storage.addEntry) }

    /// Removes a drink, and its "Undo" with it: the toast's Undo would act on an entry that
    /// is already gone.
    func deleteDrink(_ id: String) {
        storage.deleteEntry(id)
        entries.removeAll { $0.id == id }
        drinkUndo.withdraw(id)
    }

    // MARK: - Water

    /// Logs a glass of water now, and saves it.
    func addWater(eventId: String, volumeMl: Double) -> WaterEntry {
        let entry = WaterEntry(id: generateId(), eventId: eventId, timestamp: Date(), volumeMl: volumeMl)
        storage.addWaterEntry(entry)
        waterEntries.append(entry)
        return entry
    }

    /// Removes a glass of water, and its "added" toast with it.
    func deleteWater(_ id: String) {
        storage.deleteWaterEntry(id)
        waterEntries.removeAll { $0.id == id }
        waterUndo.withdraw(id)
    }

    /// Puts a removed glass back as it was. False when it is already here.
    func restoreWater(_ entry: WaterEntry) -> Bool { restore(entry, in: \.waterEntries, save: storage.addWaterEntry) }

    // MARK: - Food

    /// Logs food now, and saves it.
    @discardableResult
    func addFood(eventId: String, type: StomachState) -> FoodEntry {
        let entry = FoodEntry(id: generateId(), eventId: eventId, type: type, timestamp: Date())
        storage.addFoodEntry(entry)
        foodEntries.append(entry)
        return entry
    }

    func deleteFood(_ id: String) {
        storage.deleteFoodEntry(id)
        foodEntries.removeAll { $0.id == id }
    }

    /// Puts removed food back as it was. False when it is already here.
    func restoreFood(_ entry: FoodEntry) -> Bool { restore(entry, in: \.foodEntries, save: storage.addFoodEntry) }

    /// Saves a removed log and puts it back in its list. False when it is already there.
    private func restore<Entry: Identifiable>(
        _ entry: Entry, in list: ReferenceWritableKeyPath<NightStore, [Entry]>, save: (Entry) -> Void
    ) -> Bool {
        guard !self[keyPath: list].contains(where: { $0.id == entry.id }) else { return false }
        save(entry)
        self[keyPath: list].append(entry)
        return true
    }
}

/// One "Undo" toast: the log it would take back, for the 5 seconds the toast stays up.
@MainActor
@Observable
final class UndoOffer<Entry: Identifiable> {
    var entry: Entry?
    @ObservationIgnored private var timer: Task<Void, Never>?

    /// Shows "Undo" for this log for 5 seconds, in place of the one before.
    func offer(_ entry: Entry) {
        timer?.cancel()
        self.entry = entry
        timer = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            // A cancelled timer wakes at once: the next log's toast is up by then.
            guard !Task.isCancelled else { return }
            self.entry = nil
        }
    }

    /// Takes the toast down for good and hands back its log, if it was up.
    func take() -> Entry? {
        timer?.cancel()
        timer = nil
        guard let taken = entry else { return nil }
        entry = nil
        return taken
    }

    /// Takes the toast down when it is this log's: its log is gone.
    func withdraw(_ id: Entry.ID) {
        if entry?.id == id { _ = take() }
    }
}
