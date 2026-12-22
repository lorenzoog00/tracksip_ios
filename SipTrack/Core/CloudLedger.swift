import Foundation

/// Which nights and drinks the account is known to hold, and which have a change here on its
/// way. It lets a pull tell "deleted on another device" from "not uploaded yet", and an edit
/// made elsewhere from an older copy of this phone's own (`NightStore.mergeCloudEvents`).
nonisolated struct CloudLedger: Codable, Equatable {
    /// One record: a night or a drink, by id.
    enum Key: Hashable, Codable {
        case night(String), drink(String)
    }

    /// The records the account holds, as far as this phone knows.
    private var inCloud: Set<Key> = []
    /// Each record with a write not yet confirmed, and the number of its latest write.
    private var pending: [Key: Int] = [:]
    /// The number of each record's latest write, confirmed or not: a pull that started before
    /// it read an older copy (`isBusy`).
    private var touched: [Key: Int] = [:]
    /// The number of the latest write so far. A pull notes it when it starts (`writeFence`).
    private(set) var writeCount = 0

    func isInCloud(_ key: Key) -> Bool { inCloud.contains(key) }
    func isPending(_ key: Key) -> Bool { pending[key] != nil }
    /// Every record with a write not yet confirmed.
    var pendingKeys: [Key] { Array(pending.keys) }

    /// True when this phone's copy of `key` wins over a pull's: a write of it is on its way,
    /// or one began after the pull started (`fence`), so the pull read an older copy.
    func isBusy(_ key: Key, since fence: Int?) -> Bool {
        isPending(key) || (touched[key] ?? 0) > (fence ?? .max)
    }

    /// The records whose latest write is numbered `upTo` or lower and was never confirmed:
    /// left by an earlier launch, whose write can no longer report back.
    func pendingKeys(upTo number: Int) -> [Key] {
        pending.filter { $0.value <= number }.map(\.key)
    }

    /// A write of `key` is about to leave. Returns its number, for `finished`.
    mutating func begin(_ key: Key) -> Int {
        writeCount += 1
        pending[key] = writeCount
        touched[key] = writeCount
        return writeCount
    }

    /// A write reached the account. It clears the record's pending mark only if no later
    /// write of it has left since; a write that failed leaves the mark for "Retry".
    mutating func finished(_ key: Key, write: Int, deleted: Bool) {
        seen(key, inCloud: !deleted)
        if pending[key] == write { pending[key] = nil }
    }

    /// The account was read and holds the record (or no longer does).
    mutating func seen(_ key: Key, inCloud present: Bool) {
        if present { inCloud.insert(key) } else { inCloud.remove(key) }
    }
}

/// A night's water and food, which the account keeps on the night's own document: they are
/// only ever added or removed, so two copies with the same ids are the same.
struct CloudNightLogs: Equatable {
    var water: [WaterEntry] = [], food: [FoodEntry] = []

    func same(as other: CloudNightLogs) -> Bool {
        Set(water.map(\.id)) == Set(other.water.map(\.id)) && Set(food.map(\.id)) == Set(other.food.map(\.id))
    }
}

/// The fields of a night and a drink that the account holds, to compare a copy here with the
/// account's. Times are compared to the millisecond, as the account stores them.
nonisolated enum CloudFields {
    static func same(_ a: NightEvent, _ b: NightEvent) -> Bool {
        let times = ms(a.startTime) == ms(b.startTime) && a.endTime.map(ms) == b.endTime.map(ms)
        let text = a.name == b.name && a.notes == b.notes && a.stomachState == b.stomachState
        return times && text && a.drivingMode == b.drivingMode && a.bacLimit == b.bacLimit && a.targetBAC == b.targetBAC
    }

    static func same(_ a: DrinkEntry, _ b: DrinkEntry) -> Bool {
        let what = a.eventId == b.eventId && a.drinkTypeId == b.drinkTypeId && a.quantity == b.quantity
        let when = ms(a.timestamp) == ms(b.timestamp) && a.comment == b.comment
        return what && when && a.volumeOverrideMl == b.volumeOverrideMl && a.abvOverride == b.abvOverride
    }

    /// `local` with the account's fields from `cloud`; what only this phone keeps stays.
    static func taking(_ cloud: NightEvent, into local: NightEvent) -> NightEvent {
        var night = local
        night.name = cloud.name
        night.startTime = cloud.startTime
        night.endTime = cloud.endTime
        night.drivingMode = cloud.drivingMode
        night.bacLimit = cloud.bacLimit
        night.notes = cloud.notes
        (night.stomachState, night.stomachStateTimestamp, night.targetBAC) = (cloud.stomachState, cloud.stomachStateTimestamp, cloud.targetBAC)
        return night
    }

    static func taking(_ cloud: DrinkEntry, into local: DrinkEntry) -> DrinkEntry {
        var drink = cloud
        drink.servingSizeLabel = local.servingSizeLabel
        return drink
    }

    private static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
}
