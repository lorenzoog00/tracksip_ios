import Foundation

/// What this phone knows about its nights and drinks in the account: which records the
/// account is known to hold, and which have a change here that has not reached it yet.
///
/// It is what lets a pull tell "deleted on another device" from "not uploaded yet": a record
/// missing from the account is removed here only when the account had it and nothing here
/// is still on its way. And a record edited on another device takes the account's copy only
/// when this phone has no change of its own waiting.
nonisolated struct CloudLedger: Codable, Equatable {
    /// One record: a night or a drink, by id.
    enum Key: Hashable {
        case night(String), drink(String)

        var text: String {
            switch self {
            case .night(let id): return "night:\(id)"
            case .drink(let id): return "drink:\(id)"
            }
        }
    }

    /// The records the account holds, as far as this phone knows.
    private(set) var inCloud: Set<String> = []
    /// Each record with a write not yet confirmed, and the number of its latest write.
    private(set) var pending: [String: Int] = [:]
    /// The number of each record's latest write, confirmed or not: a pull that started before
    /// it read an older copy (`isBusy`).
    private var touched: [String: Int] = [:]
    private var lastWrite = 0

    /// The number of the latest write so far. A pull notes it when it starts (`writeFence`).
    var writeCount: Int { lastWrite }

    /// True when this phone's copy of `key` wins over a pull's: a write of it is on its way,
    /// or one began after the pull started (`fence`), so the pull read an older copy.
    func isBusy(_ key: Key, since fence: Int?) -> Bool {
        if isPending(key) { return true }
        guard let fence else { return false }
        return (touched[key.text] ?? 0) > fence
    }

    /// The records whose latest write is numbered `upTo` or lower and was never confirmed:
    /// left by an earlier launch, whose write can no longer report back.
    func pendingKeys(upTo number: Int) -> [Key] {
        Self.keys(pending.filter { $0.value <= number }.keys)
    }

    func isInCloud(_ key: Key) -> Bool { inCloud.contains(key.text) }

    /// Every record with a write not yet confirmed.
    var pendingKeys: [Key] { Self.keys(pending.keys) }

    private static func keys(_ texts: some Sequence<String>) -> [Key] {
        texts.sorted().compactMap { text in
            if text.hasPrefix("night:") { return .night(String(text.dropFirst(6))) }
            if text.hasPrefix("drink:") { return .drink(String(text.dropFirst(6))) }
            return nil
        }
    }

    func isPending(_ key: Key) -> Bool { pending[key.text] != nil }

    /// A write of `key` is about to leave. Returns its number, for `finished`.
    mutating func begin(_ key: Key) -> Int {
        lastWrite += 1
        pending[key.text] = lastWrite
        touched[key.text] = lastWrite
        return lastWrite
    }

    /// A write reached the account. It clears the record's pending mark only if no later
    /// write of it has left since; a write that failed leaves the mark for "Retry".
    mutating func finished(_ key: Key, write: Int, deleted: Bool) {
        if deleted { inCloud.remove(key.text) } else { inCloud.insert(key.text) }
        if pending[key.text] == write { pending[key.text] = nil }
    }

    /// The account was read and holds the record (or no longer does).
    mutating func seen(_ key: Key, inCloud present: Bool) {
        if present { inCloud.insert(key.text) } else { inCloud.remove(key.text) }
    }
}

/// The fields of a night and a drink that the account holds, to compare a copy here with the
/// account's. Times are compared to the millisecond, as the account stores them.
nonisolated enum CloudFields {
    static func same(_ a: NightEvent, _ b: NightEvent) -> Bool {
        let times = ms(a.startTime) == ms(b.startTime) && a.endTime.map(ms) == b.endTime.map(ms)
        let text = a.name == b.name && a.notes == b.notes
        return times && text && a.drivingMode == b.drivingMode && a.bacLimit == b.bacLimit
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
        return night
    }

    static func taking(_ cloud: DrinkEntry, into local: DrinkEntry) -> DrinkEntry {
        var drink = cloud
        drink.servingSizeLabel = local.servingSizeLabel
        return drink
    }

    private static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
}
