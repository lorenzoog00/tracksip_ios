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
    var undoEntry: DrinkEntry?
    /// The last glass of water logged, while its "Undo" is up.
    var undoWaterEntry: WaterEntry?

    private let storage: NightStorage
    @ObservationIgnored private var undoTask: Task<Void, Never>?
    @ObservationIgnored private var undoWaterTask: Task<Void, Never>?

    init(storage: NightStorage) {
        self.storage = storage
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
        NightLog(
            event: event,
            entries: drinks(on: event.id),
            water: waterEntries.filter { $0.eventId == event.id },
            food: food(on: event.id)
        )
    }

    func drinks(on eventId: String) -> [DrinkEntry] {
        entries.filter { $0.eventId == eventId }
    }

    func food(on eventId: String) -> [FoodEntry] {
        foodEntries.filter { $0.eventId == eventId }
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
    func restoreDrink(_ entry: DrinkEntry) -> Bool {
        guard !entries.contains(where: { $0.id == entry.id }) else { return false }
        storage.addEntry(entry)
        entries.append(entry)
        return true
    }

    /// Removes a drink, and its "Undo" with it: the toast's Undo would act on an entry that
    /// is already gone.
    func deleteDrink(_ id: String) {
        storage.deleteEntry(id)
        entries.removeAll { $0.id == id }
        if undoEntry?.id == id {
            undoTask?.cancel()
            undoTask = nil
            undoEntry = nil
        }
    }

    /// Shows "Undo" for this drink for 5 seconds.
    func offerUndo(_ entry: DrinkEntry) {
        undoTask?.cancel()
        undoEntry = entry
        undoTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            undoEntry = nil
        }
    }

    /// Stops the drink's "Undo" from running out on its own.
    func cancelUndoTimer() {
        undoTask?.cancel()
        undoTask = nil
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
        if undoWaterEntry?.id == id {
            undoWaterTask?.cancel()
            undoWaterTask = nil
            undoWaterEntry = nil
        }
    }

    /// Puts a removed glass back as it was. False when it is already here.
    func restoreWater(_ entry: WaterEntry) -> Bool {
        guard !waterEntries.contains(where: { $0.id == entry.id }) else { return false }
        storage.addWaterEntry(entry)
        waterEntries.append(entry)
        return true
    }

    /// Shows "Undo" for this glass for 5 seconds.
    func offerUndoWater(_ entry: WaterEntry) {
        undoWaterTask?.cancel()
        undoWaterEntry = entry
        undoWaterTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            // A cancelled timer wakes at once: the next glass's toast is up by then.
            guard !Task.isCancelled else { return }
            undoWaterEntry = nil
        }
    }

    /// Stops the glass's "Undo" from running out on its own.
    func cancelUndoWaterTimer() {
        undoWaterTask?.cancel()
        undoWaterTask = nil
    }

    // MARK: - Food

    /// Logs food now, and saves it.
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
    func restoreFood(_ entry: FoodEntry) -> Bool {
        guard !foodEntries.contains(where: { $0.id == entry.id }) else { return false }
        storage.addFoodEntry(entry)
        foodEntries.append(entry)
        return true
    }
}
