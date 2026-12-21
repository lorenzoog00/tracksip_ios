import Foundation
import FirebaseFirestore

/// What one of a thread's listeners delivered: a value, or that the backend ended it (the
/// night expired, we were unfriended, or a denial was transient).
nonisolated enum ThreadUpdate<Value> {
    case value(Value)
    case ended
}

/// A listener a `ThreadService` started. `cancel()` stops it; a second call does nothing.
final class ThreadWatch {
    private var onCancel: (() -> Void)?

    init(_ onCancel: @escaping () -> Void = {}) {
        self.onCancel = onCancel
    }

    func cancel() {
        onCancel?()
        onCancel = nil
    }
}

/// A photo's whole thread, from `getNightThread`: who reacted with what, and the comments,
/// oldest first, block-filtered by the server.
typealias ThreadContents = (reactions: [(uid: String, username: String, reaction: Reaction)],
                            comments: [ThreadComment])

/// The backend of a photo's reactions and comments, behind `ThreadStore`. The app's is
/// `FirebaseThreadService`, set by `AppContainer`; a test hands in its own.
@MainActor
protocol ThreadService {
    /// The signed-in account, nil when nobody is.
    func currentUid() -> String?
    /// The thread's summary doc as it changes. A missing doc is a thread nobody has touched
    /// yet: an empty summary.
    func watchSummary(_ key: NightKey, _ update: @escaping (ThreadUpdate<ThreadSummary>) -> Void) -> ThreadWatch
    /// My own reaction doc as it changes: nil when I have not reacted.
    func watchReaction(_ key: NightKey, uid: String,
                       _ update: @escaping (ThreadUpdate<Reaction?>) -> Void) -> ThreadWatch
    /// Sets my reaction (nil removes it) and answers with what the server now holds.
    func react(_ key: NightKey, reaction: Reaction?) async throws -> Reaction?
    /// The comment as stored. The server does not echo the username: it comes back empty.
    func addComment(_ key: NightKey, text: String) async throws -> ThreadComment
    func deleteComment(_ key: NightKey, id: String) async throws
    func thread(_ key: NightKey) async throws -> ThreadContents
    /// The photo is gone or not ours to see: the thread answered not-found or permission-denied.
    func isUnavailable(_ error: Error) -> Bool
}

/// `ThreadService` over the `night_threads` docs and the callables in `FirebaseManager`.
struct FirebaseThreadService: ThreadService {
    func currentUid() -> String? {
        FirebaseManager.shared.currentUserId()
    }

    private func document(_ key: NightKey) -> DocumentReference {
        Firestore.firestore().collection("night_threads").document(key.id)
    }

    func watchSummary(_ key: NightKey, _ update: @escaping (ThreadUpdate<ThreadSummary>) -> Void) -> ThreadWatch {
        let registration = document(key).addSnapshotListener { snap, error in
            guard error == nil, let snap else {
                update(.ended)
                return
            }
            update(.value(snap.data().flatMap { ThreadSummary.parse($0) } ?? ThreadSummary()))
        }
        return ThreadWatch { registration.remove() }
    }

    func watchReaction(_ key: NightKey, uid: String,
                       _ update: @escaping (ThreadUpdate<Reaction?>) -> Void) -> ThreadWatch {
        let registration = document(key).collection("reactions").document(uid)
            .addSnapshotListener { snap, error in
                guard error == nil else {
                    update(.ended)
                    return
                }
                let raw = snap?.data()?["emoji"] as? String
                update(.value(raw.flatMap { Reaction(rawValue: $0) }))
            }
        return ThreadWatch { registration.remove() }
    }

    func react(_ key: NightKey, reaction: Reaction?) async throws -> Reaction? {
        try await FirebaseManager.shared.reactToNight(key, reaction: reaction)
    }

    func addComment(_ key: NightKey, text: String) async throws -> ThreadComment {
        try await FirebaseManager.shared.addComment(key, text: text)
    }

    func deleteComment(_ key: NightKey, id: String) async throws {
        try await FirebaseManager.shared.deleteComment(key, id: id)
    }

    func thread(_ key: NightKey) async throws -> ThreadContents {
        try await FirebaseManager.shared.nightThread(key)
    }

    func isUnavailable(_ error: Error) -> Bool {
        FirebaseManager.isNightUnavailable(error)
    }
}

/// Reaches nothing: the stores of a preview or a screenshot test, and any made before
/// `AppContainer` sets the app's service. Nobody is signed in, so every store is inert.
struct NoThreadService: ThreadService {
    func currentUid() -> String? { nil }

    func watchSummary(_ key: NightKey, _ update: @escaping (ThreadUpdate<ThreadSummary>) -> Void) -> ThreadWatch {
        ThreadWatch()
    }

    func watchReaction(_ key: NightKey, uid: String,
                       _ update: @escaping (ThreadUpdate<Reaction?>) -> Void) -> ThreadWatch {
        ThreadWatch()
    }

    func react(_ key: NightKey, reaction: Reaction?) async throws -> Reaction? { throw CancellationError() }
    func addComment(_ key: NightKey, text: String) async throws -> ThreadComment { throw CancellationError() }
    func deleteComment(_ key: NightKey, id: String) async throws { throw CancellationError() }
    func thread(_ key: NightKey) async throws -> ThreadContents { throw CancellationError() }
    func isUnavailable(_ error: Error) -> Bool { false }
}
