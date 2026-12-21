import Combine
import Foundation
import FirebaseFirestore

/// A friend request sent to me, as `friend_requests` holds it.
nonisolated struct IncomingFriendRequest: Equatable {
    let from: String
    /// When it was sent; nil when its `created_at` can't be read.
    let sentAt: Date?

    /// nil without a sender. `created_at` is ms, or the Date a Timestamp is read as.
    static func parse(_ data: [String: Any]) -> IncomingFriendRequest? {
        guard let from = data["from"] as? String else { return nil }
        let sentAt = ThreadValue.date(data["created_at"]).flatMap { $0.timeIntervalSince1970.isFinite ? $0 : nil }
        return IncomingFriendRequest(from: from, sentAt: sentAt)
    }
}

/// What the server did with a friend request.
nonisolated enum FriendRequestOutcome: Equatable {
    case requested
    /// They had already asked me, so we are friends now.
    case becameFriends
}

/// The backend of `FriendsStore`: my profile, friends, requests and blocks, friends' and
/// my shared nights, and the calls that change them. Kept apart from `SocialService`,
/// which only finds people: this one is the account's social graph, with its listeners.
/// A list listener that fails says nothing (the store keeps what it showed); the ones
/// that deliver a `ListenerUpdate` end with `.ended` and are dead from then on.
@MainActor
protocol FriendsService: AccountWatching {
    func currentUid() -> String?
    /// My `public_profiles` doc as it changes: nil while I have no username.
    func watchMyProfile(uid: String, _ update: @escaping (ListenerUpdate<FriendProfile?>) -> Void) -> ListenerWatch
    /// Someone's `public_profiles` card, read once; nil when there is none.
    func profile(uid: String) async throws -> FriendProfile?
    func watchFriends(of uid: String, _ update: @escaping ([String]) -> Void) -> ListenerWatch
    func watchRequests(to uid: String, _ update: @escaping ([IncomingFriendRequest]) -> Void) -> ListenerWatch
    /// The uids I have sent a request to.
    func watchRequests(from uid: String, _ update: @escaping ([String]) -> Void) -> ListenerWatch
    func watchBlocked(by uid: String, _ update: @escaping ([String]) -> Void) -> ListenerWatch
    /// `shared_nights/{owner}` as it changes: nil when missing or unreadable as a night.
    func watchSharedNight(owner: String, _ update: @escaping (ListenerUpdate<SharedNight?>) -> Void) -> ListenerWatch
    /// `shared_nights/{owner}/ended`, the 10 copies that expire last after `bound`, latest
    /// first. A friend's query must carry the bound or the rules deny it whole.
    func watchEndedNights(owner: String, expiringAfter bound: Date,
                          _ update: @escaping (ListenerUpdate<[SharedNight]>) -> Void) -> ListenerWatch

    func claimUsername(_ name: String) async throws
    /// "" clears it. The name as saved, nil when cleared.
    func setDisplayName(_ name: String) async throws -> String?
    func sendRequest(to uid: String) async throws -> FriendRequestOutcome
    func respond(to uid: String, accept: Bool) async throws
    func cancelRequest(to uid: String) async throws
    func removeFriend(_ uid: String) async throws
    func block(_ uid: String) async throws
    func unblock(_ uid: String) async throws
    func report(_ uid: String, kind: ReportKind) async throws
    func reportComment(_ commentId: String, by authorUid: String, on key: NightKey) async throws
    /// A square JPEG; nil removes the photo.
    func setAvatar(jpeg: Data?) async throws
}

/// `FriendsService` over Firestore, which the rules let read exactly these shapes, and
/// the callables in `FirebaseManager` for every write.
struct FirebaseFriendsService: FriendsService {
    /// Nonisolated, so a store can take it as a default argument.
    nonisolated init() {}

    private var db: Firestore { Firestore.firestore() }
    private var manager: FirebaseManager { FirebaseManager.shared }

    func watchAccount(_ handler: @escaping (String?) -> Void) -> AnyCancellable {
        manager.watchAccount(handler)
    }

    func currentUid() -> String? {
        manager.currentUserId()
    }

    func watchMyProfile(uid: String, _ update: @escaping (ListenerUpdate<FriendProfile?>) -> Void) -> ListenerWatch {
        // includeMetadataChanges: a cache-only "missing" snapshot is skipped below, and the
        // server confirming it changes only metadata, which is not delivered otherwise.
        let registration = db.collection("public_profiles").document(uid)
            .addSnapshotListener(includeMetadataChanges: true) { snap, error in
                if error != nil {
                    update(.ended)
                    return
                }
                guard let snap else { return }
                // At an offline cold start the cache can report "missing" for a profile
                // that exists; wait for the server before deciding there is no username.
                if !snap.exists && snap.metadata.isFromCache { return }
                update(.value(snap.data().flatMap { FriendProfile.parse($0, uid: uid) }))
            }
        return ListenerWatch { registration.remove() }
    }

    func profile(uid: String) async throws -> FriendProfile? {
        try await manager.fetchPublicProfile(uid: uid)
    }

    func watchFriends(of uid: String, _ update: @escaping ([String]) -> Void) -> ListenerWatch {
        watchList(db.collection("friendships").document(uid).collection("friends"), row: { $0.documentID }, update)
    }

    func watchRequests(to uid: String, _ update: @escaping ([IncomingFriendRequest]) -> Void) -> ListenerWatch {
        watchList(db.collection("friend_requests").whereField("to", isEqualTo: uid),
                  row: { IncomingFriendRequest.parse(FirestoreValues.decoded($0.data())) }, update)
    }

    func watchRequests(from uid: String, _ update: @escaping ([String]) -> Void) -> ListenerWatch {
        watchList(db.collection("friend_requests").whereField("from", isEqualTo: uid),
                  row: { $0.data()["to"] as? String }, update)
    }

    func watchBlocked(by uid: String, _ update: @escaping ([String]) -> Void) -> ListenerWatch {
        watchList(db.collection("blocks").document(uid).collection("blocked"), row: { $0.documentID }, update)
    }

    func watchSharedNight(owner: String, _ update: @escaping (ListenerUpdate<SharedNight?>) -> Void) -> ListenerWatch {
        let registration = db.collection("shared_nights").document(owner)
            .addSnapshotListener { snap, error in
                guard error == nil else {
                    update(.ended)
                    return
                }
                update(.value(snap?.data().flatMap { SharedNight(firestore: FirestoreValues.decoded($0)) }))
            }
        return ListenerWatch { registration.remove() }
    }

    func watchEndedNights(owner: String, expiringAfter bound: Date,
                          _ update: @escaping (ListenerUpdate<[SharedNight]>) -> Void) -> ListenerWatch {
        let registration = db.collection("shared_nights").document(owner).collection("ended")
            .whereField("expires_at", isGreaterThan: Timestamp(date: bound))
            .order(by: "expires_at", descending: true)
            .limit(to: 10)
            .addSnapshotListener { snap, error in
                guard error == nil, let snap else {
                    update(.ended)
                    return
                }
                update(.value(snap.documents.compactMap { SharedNight(firestore: FirestoreValues.decoded($0.data())) }))
            }
        return ListenerWatch { registration.remove() }
    }

    func claimUsername(_ name: String) async throws {
        _ = try await manager.claimUsername(name)
    }

    func setDisplayName(_ name: String) async throws -> String? {
        try await manager.setDisplayName(name)
    }

    func sendRequest(to uid: String) async throws -> FriendRequestOutcome {
        try await manager.sendFriendRequest(toUid: uid) == "friends" ? .becameFriends : .requested
    }

    func respond(to uid: String, accept: Bool) async throws {
        try await manager.respondToFriendRequest(fromUid: uid, accept: accept)
    }

    func cancelRequest(to uid: String) async throws {
        try await manager.cancelFriendRequest(toUid: uid)
    }

    func removeFriend(_ uid: String) async throws {
        try await manager.removeFriend(friendUid: uid)
    }

    func block(_ uid: String) async throws {
        try await manager.blockUser(targetUid: uid)
    }

    func unblock(_ uid: String) async throws {
        try await manager.unblockUser(targetUid: uid)
    }

    func report(_ uid: String, kind: ReportKind) async throws {
        try await manager.reportUser(targetUid: uid, kind: kind.rawValue)
    }

    func reportComment(_ commentId: String, by authorUid: String, on key: NightKey) async throws {
        try await manager.reportComment(key, commentId: commentId, authorUid: authorUid)
    }

    func setAvatar(jpeg: Data?) async throws {
        // The callable takes the photo as base64, and null to remove it.
        let payload: Any = jpeg.map { $0.base64EncodedString() } ?? NSNull()
        try await manager.setAvatar(jpegBase64: payload)
    }

    /// A listener on a list of docs, each read by `row` (nil leaves the doc out). An error
    /// delivers nothing.
    private func watchList<Row>(_ query: Query, row: @escaping (QueryDocumentSnapshot) -> Row?,
                                _ update: @escaping ([Row]) -> Void) -> ListenerWatch {
        let registration = query.addSnapshotListener { snap, _ in
            guard let snap else { return }
            update(snap.documents.compactMap(row))
        }
        return ListenerWatch { registration.remove() }
    }
}
