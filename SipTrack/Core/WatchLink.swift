import Foundation

/// What the iPhone and the Watch say to each other: a request from the Watch, and the state
/// of the night from the iPhone. Both apps compile this file, so the two sides cannot drift
/// apart; each value crosses WatchConnectivity as JSON under one key (`WatchLink.wire`).
nonisolated enum WatchLink {
    /// A tap on the Watch.
    enum Request: Codable, Equatable, Sendable {
        case requestState
        case startNight
        case addDrink(typeId: String)
        case addWater
        case endNight(id: String)
    }

    /// The iPhone's answer to every request, and what it pushes when the night changes.
    struct Snapshot: Codable, Equatable, Sendable {
        var night: Night?
        var drinkTypes: [DrinkChoice]

        static let empty = Snapshot(night: nil, drinkTypes: [])
    }

    struct Night: Codable, Equatable, Sendable {
        let id: String
        let name: String
        let drinkCount: Int
        /// The projected BAC from the moment it was sent, drinks still being absorbed
        /// included, as the lock screen gets it. The Watch reads its BAC off this curve,
        /// so it rises and falls as the iPhone's does without asking again.
        let curve: [Sample]

        /// The BAC at `time`, between the curve's points; its last value past its end.
        func bac(at time: Date) -> Double {
            guard let first = curve.first, let last = curve.last else { return 0 }
            if time <= first.date { return first.bac }
            if time >= last.date { return last.bac }
            guard let upper = curve.firstIndex(where: { $0.date >= time }), upper > 0 else { return 0 }
            let before = curve[upper - 1], after = curve[upper]
            let span = after.date.timeIntervalSince(before.date)
            guard span > 0 else { return before.bac }
            return before.bac + (after.bac - before.bac) * time.timeIntervalSince(before.date) / span
        }
    }

    struct Sample: Codable, Equatable, Sendable {
        let date: Date
        let bac: Double
    }

    struct DrinkChoice: Codable, Equatable, Hashable, Identifiable, Sendable {
        let id: String
        let name: String
        let icon: String
        let abv: Double
    }

    /// The key a value travels under in a WatchConnectivity dictionary.
    static let wire = "watchLink"

    static func message(_ value: some Encodable) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(value) else { return [:] }
        return [wire: data]
    }

    static func read<Value: Decodable>(_ type: Value.Type, from message: [String: Any]) -> Value? {
        guard let data = message[wire] as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
