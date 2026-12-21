import Combine
import Foundation
import FirebaseFirestore

/// The backend of the activity bell, behind `ActivityStore`: the inbox doc
/// `activity/{uid}` (its `seen_at`: when the bell was last opened) and its rows.
/// A listener that fails ends with `.ended` and is dead from then on.
@MainActor
protocol ActivityService: AccountWatching {
    /// `seen_at` as it changes; nil while the doc or the field is missing. A `seen_at` this
    /// phone has just written reads as its local estimate, so it counts at once.
    func watchSeenAt(uid: String, _ update: @escaping (ListenerUpdate<Date?>) -> Void) -> ListenerWatch
    /// The newest `limit` rows by `at`, as they change. A row this version can't read is
    /// left out.
    func watchItems(uid: String, limit: Int, _ update: @escaping (ListenerUpdate<[ActivityItem]>) -> Void) -> ListenerWatch
    /// Marks one row opened. Fire and forget: the row may be gone, or the rules not deployed.
    func markOpened(uid: String, itemId: String)
    /// `seen_at` = the server's time, which the rules require. `completion` runs on the
    /// main actor once the server has the write or it failed.
    func markSeen(uid: String, completion: (@MainActor @Sendable () -> Void)?)
}

/// `ActivityService` over `activity/{uid}` and `activity/{uid}/items`.
struct FirebaseActivityService: ActivityService {
    /// Nonisolated, so a store can take it as a default argument.
    nonisolated init() {}

    private func inbox(_ uid: String) -> DocumentReference {
        Firestore.firestore().collection("activity").document(uid)
    }

    func watchAccount(_ handler: @escaping (String?) -> Void) -> AnyCancellable {
        FirebaseManager.shared.watchAccount(handler)
    }

    func watchSeenAt(uid: String, _ update: @escaping (ListenerUpdate<Date?>) -> Void) -> ListenerWatch {
        let registration = inbox(uid).addSnapshotListener { snap, error in
            guard error == nil, let snap else {
                update(.ended)
                return
            }
            let data = snap.data(with: .estimate).map(FirestoreValues.decoded)
            update(.value(ThreadValue.date(data?["seen_at"])))
        }
        return ListenerWatch { registration.remove() }
    }

    func watchItems(uid: String, limit: Int, _ update: @escaping (ListenerUpdate<[ActivityItem]>) -> Void) -> ListenerWatch {
        let registration = inbox(uid).collection("items")
            .order(by: "at", descending: true)
            .limit(to: limit)
            .addSnapshotListener { snap, error in
                guard error == nil, let snap else {
                    update(.ended)
                    return
                }
                update(.value(snap.documents.compactMap { doc in
                    ActivityItem.parse(FirestoreValues.decoded(doc.data()), id: doc.documentID)
                }))
            }
        return ListenerWatch { registration.remove() }
    }

    func markOpened(uid: String, itemId: String) {
        inbox(uid).collection("items").document(itemId).updateData(["opened": true], completion: nil)
    }

    func markSeen(uid: String, completion: (@MainActor @Sendable () -> Void)?) {
        inbox(uid).setData(["seen_at": FieldValue.serverTimestamp()]) { _ in
            // Firestore's callback isn't known to run on the main actor.
            guard let completion else { return }
            Task { @MainActor in completion() }
        }
    }
}
