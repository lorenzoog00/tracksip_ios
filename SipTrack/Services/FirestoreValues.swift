import Foundation
import FirebaseFirestore

/// Where a Firestore `Timestamp` meets the app. The models read and write `Date`: a service
/// hands a model what it read through `decoded`, which turns every Timestamp into a Date, and
/// writes what a model built through `encoded`, which turns every Date into the Timestamp
/// Firestore stores. Every other value, at any depth, passes through untouched.
nonisolated enum FirestoreValues {
    static func decoded(_ data: [String: Any]) -> [String: Any] {
        data.mapValues(decoded)
    }

    static func encoded(_ data: [String: Any]) -> [String: Any] {
        data.mapValues(encoded)
    }

    private static func decoded(_ value: Any) -> Any {
        switch value {
        case let timestamp as Timestamp: timestamp.dateValue()
        case let map as [String: Any]: decoded(map)
        case let list as [Any]: list.map(decoded)
        default: value
        }
    }

    private static func encoded(_ value: Any) -> Any {
        switch value {
        case let date as Date: Timestamp(date: date)
        case let map as [String: Any]: encoded(map)
        case let list as [Any]: list.map(encoded)
        default: value
        }
    }
}
