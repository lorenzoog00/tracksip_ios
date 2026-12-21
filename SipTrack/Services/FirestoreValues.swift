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

extension DocumentReference {
    /// A listener that hands `read` each snapshot, and `.ended` once Firestore ends it with
    /// an error.
    func watch<Value>(_ update: @escaping (ListenerUpdate<Value>) -> Void,
                      read: @escaping (DocumentSnapshot) -> Value) -> ListenerWatch {
        listenerWatch(addSnapshotListener, update, read: read)
    }
}

extension Query {
    /// A listener that hands `read` each snapshot, and `.ended` once Firestore ends it with
    /// an error.
    func watch<Value>(_ update: @escaping (ListenerUpdate<Value>) -> Void,
                      read: @escaping (QuerySnapshot) -> Value) -> ListenerWatch {
        listenerWatch(addSnapshotListener, update, read: read)
    }
}

/// The body of both `watch`es: their snapshots share no type.
private func listenerWatch<Snapshot, Value>(
    _ listen: (@escaping (Snapshot?, Error?) -> Void) -> ListenerRegistration,
    _ update: @escaping (ListenerUpdate<Value>) -> Void,
    read: @escaping (Snapshot) -> Value
) -> ListenerWatch {
    let registration = listen { snap, error in
        guard error == nil, let snap else {
            update(.ended)
            return
        }
        update(.value(read(snap)))
    }
    return ListenerWatch { registration.remove() }
}
