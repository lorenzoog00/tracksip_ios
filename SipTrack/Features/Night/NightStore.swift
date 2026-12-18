import Foundation
import Observation

/// Where the night's logs are kept on the phone: `DataStore` in the app, a store over a
/// test's own folder in the tests.
protocol NightStorage: AnyObject {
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

/// Every night's drinks, water and food, and the "Undo" offered for 5 seconds after a drink
/// or a glass of water. It keeps the logs in memory and on the phone, and nothing else: the
/// effects of a change (haptics, warnings, the lock screen, the cloud, the Watch, friends,
/// reminders) are `AppState`'s, which calls in here for the data and then runs them in order.
@MainActor
@Observable
final class NightStore {
    var entries: [DrinkEntry] = []
    var waterEntries: [WaterEntry] = []
    var foodEntries: [FoodEntry] = []
    /// The last drink logged, while its "Undo" is up.
    let drinkUndo: UndoOffer<DrinkEntry>
    /// The last glass of water logged, while its "Undo" is up.
    let waterUndo: UndoOffer<WaterEntry>

    private let storage: NightStorage

    init(storage: NightStorage) {
        self.storage = storage
        drinkUndo = UndoOffer()
        waterUndo = UndoOffer()
    }

    // MARK: - Loading

    /// Reads every night's logs from the phone.
    func load() {
        entries      = storage.loadEntries()
        waterEntries = storage.loadWaterEntries()
        foodEntries  = storage.loadFoodEntries()
    }

    /// Forgets every log in memory. The files are the caller's to clear.
    func clear() {
        entries = []; waterEntries = []; foodEntries = []
    }

    /// Forgets a removed night's logs in memory. The files are the caller's to clear.
    func removeLogs(ofEvent id: String) {
        entries.removeAll { $0.eventId == id }
        waterEntries.removeAll { $0.eventId == id }
        foodEntries.removeAll { $0.eventId == id }
    }

    /// Adds the drinks another device logged that this phone does not have yet.
    func mergeCloudEntries(_ cloud: [DrinkEntry]) {
        let localIds = Set(entries.map { $0.id })
        let new = cloud.filter { !localIds.contains($0.id) }
        guard !new.isEmpty else { return }
        entries.append(contentsOf: new)
        storage.saveEntries(entries)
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
