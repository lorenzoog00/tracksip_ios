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
    func loadCloudLedger() -> CloudLedger
    func saveCloudLedger(_ ledger: CloudLedger)
}

extension NightStorage {
    /// A store that keeps no ledger: every record counts as never uploaded.
    func loadCloudLedger() -> CloudLedger { CloudLedger() }
    func saveCloudLedger(_ ledger: CloudLedger) {}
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
/// warnings, the lock screen, the cloud, the Watch, friends, reminders) are `NightOperations`'s,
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
    /// Which nights and drinks the account holds, and which changes are on their way.
    @ObservationIgnored private(set) var cloudLedger = CloudLedger()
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
        cloudLedger  = storage.loadCloudLedger()
        launchWrite  = cloudLedger.writeCount
    }

    /// Forgets every night and log in memory. The files are the caller's to clear.
    func clear() {
        events = []; entries = []; waterEntries = []; foodEntries = []
        cloudLedger = CloudLedger()
    }

    /// What a pull changed in the nights.
    struct NightsMerge {
        /// A night here became incognito.
        var incognitoChanged = false
        /// The ended nights another device deleted: the caller removes them (`NightOperations`).
        var deletedElsewhere: [String] = []
        /// Nights added or edited from the account.
        var changed = false
        /// Nights this phone holds differently from the account and never sent: they go up.
        var needsSending: [NightEvent] = []
    }

    /// Brings in the account's nights.
    ///
    /// - A night this phone lacks is added, unless its delete is still on its way.
    /// - A night both hold: incognito is sticky (on in the account stays on here). The other
    ///   fields take the account's copy when the account already had this phone's last copy and
    ///   nothing here is waiting to go up; a night not known to be uploaded keeps this phone's
    ///   copy and is sent. The running night always keeps this phone's copy.
    /// - `allIds`, the ids of every night document, only from a server read: an ended night the
    ///   account held, missing now, with nothing here on its way, was deleted on another device.
    /// - `fence`, `CloudLedger.writeCount` when the read started: a night written here since then
    ///   keeps this phone's copy, as the read has an older one.
    @discardableResult
    func mergeCloudEvents(_ cloud: [NightEvent], allIds: Set<String>? = nil, fence: Int? = nil) -> NightsMerge {
        var result = NightsMerge()
        var ledger = cloudLedger
        let cloudById = Dictionary(cloud.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var merged: [NightEvent] = []
        for var local in events {
            let key = CloudLedger.Key.night(local.id)
            guard let remote = cloudById[local.id] else {
                if let allIds, !allIds.contains(local.id), ledger.isInCloud(key), !ledger.isBusy(key, since: fence), !local.isActive {
                    result.deletedElsewhere.append(local.id)
                }
                merged.append(local)
                continue
            }
            let incognito = Self.mergedIncognito(local: local.incognito, cloud: remote.incognito)
            if incognito != local.incognito {
                local.incognito = incognito
                result.incognitoChanged = true
            }
            if !CloudFields.same(local, remote), !ledger.isBusy(key, since: fence), !local.isActive {
                if ledger.isInCloud(key) {
                    local = CloudFields.taking(remote, into: local)
                    result.changed = true
                } else {
                    result.needsSending.append(local)
                }
            }
            ledger.seen(key, inCloud: true)
            merged.append(local)
        }
        let localIds = Set(events.map(\.id))
        for remote in cloud where !localIds.contains(remote.id) && !ledger.isBusy(.night(remote.id), since: fence) {
            merged.append(remote)
            ledger.seen(.night(remote.id), inCloud: true)
            result.changed = true
        }
        if result.changed || result.incognitoChanged {
            events = merged
            storage.saveEvents(events)
        }
        saveLedger(ledger)
        return result
    }

    /// Incognito is sticky across devices: a night incognito in the cloud stays
    /// incognito locally, whatever this device last knew.
    nonisolated static func mergedIncognito(local: Bool?, cloud: Bool?) -> Bool? {
        cloud == true ? true : local
    }

    /// What a pull changed in the drinks.
    struct DrinksMerge {
        /// Drinks added, edited or removed from the account.
        var changed = false
        /// Drinks this phone holds differently from the account and never sent: they go up.
        var needsSending: [DrinkEntry] = []
    }

    /// Brings in the account's drinks, by the rules of `mergeCloudEvents`: a drink of a night
    /// this phone does not hold is left out, and the running night's drinks are only added to.
    @discardableResult
    func mergeCloudEntries(_ cloud: [DrinkEntry], allIds: Set<String>? = nil, fence: Int? = nil) -> DrinksMerge {
        var result = DrinksMerge()
        var ledger = cloudLedger
        let nights = Dictionary(events.map { ($0.id, $0.isActive) }, uniquingKeysWith: { first, _ in first })
        let cloudById = Dictionary(cloud.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var merged: [DrinkEntry] = []
        for local in entries {
            let key = CloudLedger.Key.drink(local.id)
            let settled = !ledger.isBusy(key, since: fence) && nights[local.eventId] == false
            guard let remote = cloudById[local.id] else {
                if let allIds, !allIds.contains(local.id), ledger.isInCloud(key), settled {
                    ledger.seen(key, inCloud: false)
                    result.changed = true
                } else {
                    merged.append(local)
                }
                continue
            }
            if !CloudFields.same(local, remote), settled {
                if ledger.isInCloud(key) {
                    merged.append(CloudFields.taking(remote, into: local))
                    result.changed = true
                } else {
                    merged.append(local)
                    result.needsSending.append(local)
                }
            } else {
                merged.append(local)
            }
            ledger.seen(key, inCloud: true)
        }
        let localIds = Set(entries.map(\.id))
        for remote in cloud where !localIds.contains(remote.id) && nights[remote.eventId] != nil
            && !ledger.isBusy(.drink(remote.id), since: fence) {
            merged.append(remote)
            ledger.seen(.drink(remote.id), inCloud: true)
            result.changed = true
        }
        if result.changed {
            let kept = Set(merged.map(\.id))
            for gone in entries where !kept.contains(gone.id) { drinkUndo.withdraw(gone.id) }
            entries = merged
            storage.saveEntries(entries)
        }
        saveLedger(ledger)
        return result
    }

    // MARK: - The account's copy

    /// A write of `key` to the account is leaving now. Returns its number for `finishCloudWrite`.
    /// Signed out, a write reaches no account and "succeeds" doing nothing: the ledger is left
    /// alone (0), or the next sign-in would take those records for deleted.
    func beginCloudWrite(_ key: CloudLedger.Key) -> Int {
        guard sources.uid() != nil else { return 0 }
        var ledger = cloudLedger
        let number = ledger.begin(key)
        saveLedger(ledger)
        return number
    }

    /// The write numbered `write` reached the account.
    func finishCloudWrite(_ key: CloudLedger.Key, write: Int, deleted: Bool = false) {
        guard write != 0, sources.uid() != nil else { return }
        var ledger = cloudLedger
        ledger.finished(key, write: write, deleted: deleted)
        saveLedger(ledger)
    }

    /// The signed-in account now, for a write queued under another to drop itself.
    func currentUid() -> String? { sources.uid() }

    /// The ledger's last write when this launch read the phone's files: a write numbered up to
    /// it can no longer report back.
    @ObservationIgnored private(set) var launchWrite = 0

    /// Records whose write was left unconfirmed by an earlier launch: sent again after the
    /// next pull from the server (`CloudSync.apply`).
    var unconfirmedFromBefore: [CloudLedger.Key] {
        cloudLedger.pendingKeys(upTo: launchWrite)
    }

    /// Deletes made here that have not reached the account: "Retry" sends them again.
    var unsentDeletes: [CloudLedger.Key] {
        let nights = Set(events.map(\.id))
        let drinks = Set(entries.map(\.id))
        return cloudLedger.pendingKeys.filter { key in
            switch key {
            case .night(let id): return !nights.contains(id)
            case .drink(let id): return !drinks.contains(id)
            }
        }
    }

    private func saveLedger(_ ledger: CloudLedger) {
        guard ledger != cloudLedger else { return }
        cloudLedger = ledger
        storage.saveCloudLedger(ledger)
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
        NightLog(event, from: entries, water: waterEntries, food: foodEntries)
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
