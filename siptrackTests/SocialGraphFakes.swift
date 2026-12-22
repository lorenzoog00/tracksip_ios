//
//  SocialGraphFakes.swift
//  siptrackTests
//

import Combine
import Foundation
@testable import siptrack

// The backends of `FriendsStore` and `ActivityStore`, driven by the test: `signIn` plays
// the account changing, and each listener the store starts is kept by name so the test can
// answer it as Firestore would. A listener the store stops leaves `open`. The stores hop
// to the main actor with each answer: `settle` (FriendsFakes) lets them.

/// The account a fake hands its store, and the store's handler for it.
@MainActor
final class FakeAccount {
    private(set) var uid: String?
    private var handler: ((String?) -> Void)?

    func watch(_ handler: @escaping (String?) -> Void) -> AnyCancellable {
        self.handler = handler
        return AnyCancellable { [weak self] in self?.handler = nil }
    }

    func signIn(_ uid: String?) {
        self.uid = uid
        handler?(uid)
    }
}

@MainActor
final class FakeFriendsService: FriendsService {
    let account = FakeAccount()
    /// The listeners running, by name: "profile", "friends", "incoming", "outgoing",
    /// "blocked", "night:{owner}" and "ended:{owner}".
    var open: Set<String> { Set(listeners.keys) }
    /// Public profiles by uid, for the store's one-off reads.
    var profiles: [String: FriendProfile] = [:]
    var sendOutcome = FriendRequestOutcome.requested
    /// Thrown by every call that changes something.
    var callError: Error?
    /// The calls that change something, in order, as "name uid".
    private(set) var calls: [String] = []

    private var listeners: [String: Any] = [:]

    func watchAccount(_ handler: @escaping (String?) -> Void) -> AnyCancellable { account.watch(handler) }
    func currentUid() -> String? { account.uid }

    private func keep(_ update: Any, as name: String) -> ListenerWatch {
        listeners[name] = update
        return ListenerWatch { [weak self] in self?.listeners[name] = nil }
    }

    /// Answers the listener called `name`, if it runs.
    func deliver<Value>(_ value: Value, to name: String) {
        (listeners[name] as? (Value) -> Void)?(value)
    }

    func watchMyProfile(uid: String, _ update: @escaping (ListenerUpdate<FriendProfile?>) -> Void) -> ListenerWatch {
        keep(update, as: "profile")
    }

    func profile(uid: String) async throws -> FriendProfile? { profiles[uid] }

    func watchFriends(of uid: String, _ update: @escaping ([String]) -> Void) -> ListenerWatch {
        keep(update, as: "friends")
    }

    func watchRequests(to uid: String, _ update: @escaping ([IncomingFriendRequest]) -> Void) -> ListenerWatch {
        keep(update, as: "incoming")
    }

    func watchRequests(from uid: String, _ update: @escaping ([String]) -> Void) -> ListenerWatch {
        keep(update, as: "outgoing")
    }

    func watchBlocked(by uid: String, _ update: @escaping ([String]) -> Void) -> ListenerWatch {
        keep(update, as: "blocked")
    }

    func watchSharedNight(owner: String, _ update: @escaping (ListenerUpdate<SharedNight?>) -> Void) -> ListenerWatch {
        keep(update, as: "night:\(owner)")
    }

    func watchEndedNights(owner: String, expiringAfter bound: Date,
                          _ update: @escaping (ListenerUpdate<[SharedNight]>) -> Void) -> ListenerWatch {
        keep(update, as: "ended:\(owner)")
    }

    private func record(_ call: String) throws {
        calls.append(call)
        if let callError { throw callError }
    }

    func claimUsername(_ name: String) async throws { try record("claimUsername \(name)") }
    func setDisplayName(_ name: String) async throws -> String? {
        try record("setDisplayName \(name)")
        return name.isEmpty ? nil : name
    }
    func sendRequest(to uid: String) async throws -> FriendRequestOutcome {
        try record("sendRequest \(uid)")
        return sendOutcome
    }
    func respond(to uid: String, accept: Bool) async throws { try record("\(accept ? "accept" : "decline") \(uid)") }
    func cancelRequest(to uid: String) async throws { try record("cancelRequest \(uid)") }
    func removeFriend(_ uid: String) async throws { try record("removeFriend \(uid)") }
    func block(_ uid: String) async throws { try record("block \(uid)") }
    func unblock(_ uid: String) async throws { try record("unblock \(uid)") }
    func report(_ uid: String, kind: ReportKind) async throws { try record("report \(uid)") }
    func reportComment(_ commentId: String, by authorUid: String, on key: NightKey) async throws {
        try record("reportComment \(commentId)")
    }
    func reportPost(_ post: PhotoPost) async throws { try record("reportPost \(post.id)") }
    func setAvatar(jpeg: Data?) async throws { try record("setAvatar") }
}

@MainActor
final class FakeActivityService: ActivityService {
    let account = FakeAccount()
    private(set) var seenAtWatch: ((ListenerUpdate<Date?>) -> Void)?
    private(set) var itemsWatch: ((ListenerUpdate<[ActivityItem]>) -> Void)?
    /// The rows marked opened, in order.
    private(set) var opened: [String] = []
    /// How many times `seen_at` was written.
    private(set) var seenWrites = 0

    func watchAccount(_ handler: @escaping (String?) -> Void) -> AnyCancellable { account.watch(handler) }

    func watchSeenAt(uid: String, _ update: @escaping (ListenerUpdate<Date?>) -> Void) -> ListenerWatch {
        seenAtWatch = update
        return ListenerWatch { [weak self] in self?.seenAtWatch = nil }
    }

    func watchItems(uid: String, limit: Int, _ update: @escaping (ListenerUpdate<[ActivityItem]>) -> Void) -> ListenerWatch {
        itemsWatch = update
        return ListenerWatch { [weak self] in self?.itemsWatch = nil }
    }

    func markOpened(uid: String, itemId: String) { opened.append(itemId) }

    func markSeen(uid: String, completion: (@MainActor @Sendable () -> Void)?) {
        seenWrites += 1
        completion?()
    }
}
