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
    func saveWaterEntries(_ entries: [WaterEntry])
    func saveFoodEntries(_ entries: [FoodEntry])
    func loadCloudLedger() -> CloudLedger
    func saveCloudLedger(_ ledger: CloudLedger)
}

/// A store that keeps no ledger: every record counts as never uploaded.
extension NightStorage {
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

    /// What a pull changed: records added, edited or removed; a night turned incognito; ended
    /// nights deleted elsewhere, for `NightOperations` to remove; records never sent, to go up.
    struct CloudMerge<Record> {
        var changed = false, incognitoChanged = false
        var deletedElsewhere: [String] = [], needsSending: [Record] = []
    }

    /// Brings in the account's nights. Incognito is sticky. A night the account adds comes in;
    /// one it edited takes its copy, and one it no longer holds (`allIds`, a server read) was
    /// deleted elsewhere. Neither happens to the running night, to one with a write of this
    /// phone's on its way, or to one written since the read began (`fence`). A night never known
    /// to be uploaded keeps this phone's copy and is sent. A night's water and food (`logs`, by
    /// night; none for a night an older app wrote) come and go with it.
    @discardableResult
    func mergeCloudEvents(_ cloud: [NightEvent], logs: [String: CloudNightLogs] = [:], allIds: Set<String>? = nil,
                          fence: Int? = nil) -> CloudMerge<NightEvent> {
        var ledger = cloudLedger
        let incognito = Dictionary(cloud.map { ($0.id, $0.incognito) }, uniquingKeysWith: { first, _ in first })
        var local = events
        for i in local.indices {
            guard let cloud = incognito[local[i].id] else { continue }
            local[i].incognito = Self.mergedIncognito(local: local[i].incognito, cloud: cloud)
        }
        var taken = Set(cloud.map(\.id)).subtracting(local.map(\.id))
        let out = Self.merge(local, with: cloud, allIds: allIds, fence: fence, ledger: &ledger, key: CloudLedger.Key.night,
                             settled: { !$0.isActive }, mayAdd: { _ in true },
                             same: { CloudFields.same($0, $1) && logs[$0.id]?.same(as: self.logs(of: $0.id)) != false },
                             taking: { taken.insert($0.id); return CloudFields.taking($0, into: $1) })
        let result = CloudMerge(changed: out.changed, incognitoChanged: local != events,
                                deletedElsewhere: out.gone, needsSending: out.needsSending)
        if result.changed || result.incognitoChanged {
            events = out.records
            storage.saveEvents(events)
        }
        let replaced = taken.intersection(out.records.map(\.id)).filter { logs[$0] != nil }
        if !replaced.isEmpty {
            waterEntries = waterEntries.filter { !replaced.contains($0.eventId) } + replaced.flatMap { logs[$0]?.water ?? [] }
            foodEntries = foodEntries.filter { !replaced.contains($0.eventId) } + replaced.flatMap { logs[$0]?.food ?? [] }
            storage.saveWaterEntries(waterEntries)
            storage.saveFoodEntries(foodEntries)
        }
        saveLedger(ledger)
        return result
    }

    /// Incognito is sticky across devices: a night incognito in the cloud stays
    /// incognito locally, whatever this device last knew.
    nonisolated static func mergedIncognito(local: Bool?, cloud: Bool?) -> Bool? {
        cloud == true ? true : local
    }

    /// Brings in the account's drinks by the rules of `mergeCloudEvents`, leaving out those of
    /// nights this phone lacks. A drink deleted on another device goes here at once.
    @discardableResult
    func mergeCloudEntries(_ cloud: [DrinkEntry], allIds: Set<String>? = nil, fence: Int? = nil) -> CloudMerge<DrinkEntry> {
        var ledger = cloudLedger
        let nights = Dictionary(events.map { ($0.id, $0.isActive) }, uniquingKeysWith: { first, _ in first })
        let out = Self.merge(entries, with: cloud, allIds: allIds, fence: fence, ledger: &ledger, key: CloudLedger.Key.drink,
                             settled: { nights[$0.eventId] == false }, mayAdd: { nights[$0.eventId] != nil },
                             same: CloudFields.same, taking: { CloudFields.taking($0, into: $1) })
        let gone = Set(out.gone)
        gone.forEach { ledger.seen(.drink($0), inCloud: false); drinkUndo.withdraw($0) }
        let result = CloudMerge(changed: out.changed || !gone.isEmpty, needsSending: out.needsSending)
        if result.changed {
            entries = out.records.filter { !gone.contains($0.id) }
            storage.saveEntries(entries)
        }
        saveLedger(ledger)
        return result
    }

    /// The rules both merges share. `gone`: records the account deleted, still in `records`.
    /// `settled`: a record may take the account's copy or go. `mayAdd`: a new one is wanted.
    private static func merge<R: Identifiable>(
        _ local: [R], with cloud: [R], allIds: Set<String>?, fence: Int?, ledger: inout CloudLedger,
        key: (String) -> CloudLedger.Key, settled: (R) -> Bool, mayAdd: (R) -> Bool,
        same: (R, R) -> Bool, taking: (R, R) -> R
    ) -> (records: [R], gone: [String], changed: Bool, needsSending: [R]) where R.ID == String {
        let cloudById = Dictionary(cloud.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var records: [R] = [], gone: [String] = [], needsSending: [R] = [], changed = false
        for record in local {
            let k = key(record.id)
            let free = settled(record) && !ledger.isBusy(k, since: fence)
            guard let remote = cloudById[record.id] else {
                if let allIds, !allIds.contains(record.id), ledger.isInCloud(k), free { gone.append(record.id) }
                records.append(record)
                continue
            }
            if free, !same(record, remote), ledger.isInCloud(k) {
                records.append(taking(remote, record))
                changed = true
            } else {
                if free, !same(record, remote) { needsSending.append(record) }
                records.append(record)
            }
            ledger.seen(k, inCloud: true)
        }
        let localIds = Set(local.map(\.id))
        for remote in cloud where !localIds.contains(remote.id) && mayAdd(remote) && !ledger.isBusy(key(remote.id), since: fence) {
            records.append(remote)
            ledger.seen(key(remote.id), inCloud: true)
            changed = true
        }
        return (records, gone, changed, needsSending)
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

    /// The ledger's last write when this launch read the files: those up to it can't report back.
    @ObservationIgnored private(set) var launchWrite = 0

    /// Records an earlier launch left unconfirmed: sent again after a server pull (`CloudSync`).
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
        NightLog(event, from: entries, water: waterEntries, food: foodEntries, previous: events)
    }

    func drinks(on eventId: String) -> [DrinkEntry] { entries.filter { $0.eventId == eventId } }
    func water(on eventId: String) -> [WaterEntry] { waterEntries.filter { $0.eventId == eventId } }
    func food(on eventId: String) -> [FoodEntry] { foodEntries.filter { $0.eventId == eventId } }
    /// The night's water and food, as its document carries them to the account.
    func logs(of eventId: String) -> CloudNightLogs { CloudNightLogs(water: water(on: eventId), food: food(on: eventId)) }

    /// When each drink, glass of water and food of the night was logged.
    func logTimes(on eventId: String) -> [Date] {
        drinks(on: eventId).map(\.timestamp) + water(on: eventId).map(\.timestamp) + food(on: eventId).map(\.timestamp)
    }

    // MARK: - Drinks

    /// Logs a drink now, and saves it. The drink keeps its type's volume and strength as its own,
    /// so its dose stays right on a phone whose catalog lacks the type or after the type changes.
    func addDrink(
        eventId: String, drinkTypeId: String, quantity: Int, comment: String?,
        volumeOverride: Double?, abvOverride: Double?, servingSizeLabel: String?
    ) -> DrinkEntry {
        let type = sources.drinkTypes().first { $0.id == drinkTypeId }
        let entry = DrinkEntry(
            id: generateId(), eventId: eventId, drinkTypeId: drinkTypeId, timestamp: Date(),
            quantity: quantity, comment: comment,
            volumeOverrideMl: volumeOverride ?? type?.defaultVolumeMl, abvOverride: abvOverride ?? type?.defaultAbv,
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

    /// What the night screen's toast says was added and offers to take back: the newest of the
    /// drink and the glass of water still on offer.
    func newestUndo(on eventId: String) -> NightLogItem? {
        let drink = drinkUndo.entry.flatMap { $0.eventId == eventId ? NightLogItem.drink($0) : nil }
        let water = waterUndo.entry.flatMap { $0.eventId == eventId ? NightLogItem.water($0) : nil }
        guard let drink, let water else { return drink ?? water }
        return drink.timestamp > water.timestamp ? drink : water
    }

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
