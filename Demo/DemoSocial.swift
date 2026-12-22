import Combine
import Foundation

/// The demo's social backend: friends, the feed's nights and photos, their threads and my
/// activity, all served from one in-memory `DemoSocialWorld` that starts fresh at launch.
/// Writes change the world and every open listener hears it, as Firestore's would after a
/// callable; nothing is kept and no call leaves the phone.
final class DemoSocial {
    private var world: DemoSocialWorld
    /// The open listeners, each re-reading the world and delivering what it reads.
    private var listeners: [UUID: () -> Void] = [:]
    private let me = DemoCast.me.uid
    /// When my account was made, as `DemoAccount` dates it.
    private let joined: Date?

    init(now: Date, morning: Bool) {
        world = DemoSocialWorld.evening(of: now, morning: morning)
        joined = Calendar.current.date(byAdding: .month, value: -8, to: now)
    }

    /// A friend's public card, for `FriendProfileReads`.
    func publicProfile(uid: String) async -> FriendProfile? { world.profiles[uid] }

    /// A friend's stats card; nil for someone who isn't my friend, as the rules deny it.
    func stats(uid: String) async -> ProfileStats? {
        world.friends.contains(uid) ? world.stats[uid] : nil
    }

    /// A comment as stored, with the people it names by `@username` as its mentions.
    static func comment(_ text: String, by author: FriendProfile, at date: Date,
                        people: [FriendProfile]) -> ThreadComment {
        let lowered = text.lowercased()
        let mentions = people.filter { lowered.contains("@\($0.username.lowercased())") }
            .map { ThreadMention(uid: $0.uid, username: $0.username) }
        return ThreadComment(id: PhotoPostId.make(), uid: author.uid, username: author.username, text: text,
                             mentions: mentions, at: date)
    }

    // MARK: - Listening

    /// Delivers `read` of the world on the main actor, now and after every change, until cancelled.
    private func listen<Value>(_ read: @escaping (DemoSocialWorld) -> Value,
                               _ deliver: @escaping (Value) -> Void) -> ListenerWatch {
        let id = UUID()
        listeners[id] = { [weak self] in
            guard let self else { return }
            deliver(read(self.world))
        }
        // Like a snapshot listener, the first answer comes after the call returns.
        Task { [weak self] in self?.listeners[id]?() }
        return ListenerWatch { [weak self] in self?.listeners[id] = nil }
    }

    /// Changes the world, then tells every listener still open.
    private func change(_ edit: (inout DemoSocialWorld) -> Void) {
        edit(&world)
        for id in Array(listeners.keys) { listeners[id]?() }
    }

    private var myUsername: String { world.profiles[me]?.username ?? "" }
}

// MARK: - FriendsService

extension DemoSocial: FriendsService {
    func watchAccount(_ handler: @escaping (String?) -> Void) -> AnyCancellable {
        Just(me).receive(on: RunLoop.main).sink { handler($0) }
    }

    func currentUid() -> String? { me }

    func watchMyProfile(uid: String, _ update: @escaping (ListenerUpdate<FriendProfile?>) -> Void) -> ListenerWatch {
        listen({ $0.profiles[uid] }) { update(.value($0)) }
    }

    func profile(uid: String) async throws -> FriendProfile? { world.profiles[uid] }

    func watchFriends(of uid: String, _ update: @escaping ([String]) -> Void) -> ListenerWatch {
        listen({ [me] world in uid == me ? world.friends : [] }, update)
    }

    func watchRequests(to uid: String, _ update: @escaping ([IncomingFriendRequest]) -> Void) -> ListenerWatch {
        listen({ [me] world in uid == me ? world.incoming : [] }, update)
    }

    func watchRequests(from uid: String, _ update: @escaping ([String]) -> Void) -> ListenerWatch {
        listen({ [me] world in uid == me ? world.outgoing : [] }, update)
    }

    func watchBlocked(by uid: String, _ update: @escaping ([String]) -> Void) -> ListenerWatch {
        listen({ [me] world in uid == me ? world.blocked : [] }, update)
    }

    func watchSharedNight(owner: String, _ update: @escaping (ListenerUpdate<SharedNight?>) -> Void) -> ListenerWatch {
        listen({ $0.liveNights[owner] }) { update(.value($0)) }
    }

    func watchEndedNights(owner: String, expiringAfter bound: Date,
                          _ update: @escaping (ListenerUpdate<[SharedNight]>) -> Void) -> ListenerWatch {
        listen({ world in
            Array((world.endedNights[owner] ?? []).filter { $0.expiresAt > bound }
                .sorted { $0.expiresAt > $1.expiresAt }.prefix(10))
        }) { update(.value($0)) }
    }

    func claimUsername(_ name: String) async throws {
        change { $0.profiles[me]?.username = name }
    }

    func setDisplayName(_ name: String) async throws -> String? {
        let saved = FriendProfile.displayName(name)
        change { $0.profiles[me]?.name = saved }
        return saved
    }

    func sendRequest(to uid: String) async throws -> FriendRequestOutcome {
        guard world.incoming.contains(where: { $0.from == uid }) else {
            change { if !$0.outgoing.contains(uid) { $0.outgoing.append(uid) } }
            return .requested
        }
        try await respond(to: uid, accept: true)
        return .becameFriends
    }

    func respond(to uid: String, accept: Bool) async throws {
        change { world in
            world.incoming.removeAll { $0.from == uid }
            if accept, !world.friends.contains(uid) { world.friends.append(uid) }
        }
    }

    func cancelRequest(to uid: String) async throws {
        change { $0.outgoing.removeAll { $0 == uid } }
    }

    func removeFriend(_ uid: String) async throws {
        change { $0.friends.removeAll { $0 == uid } }
    }

    /// As the server does: the friendship and requests either way go with the block.
    func block(_ uid: String) async throws {
        change { world in
            world.friends.removeAll { $0 == uid }
            world.outgoing.removeAll { $0 == uid }
            world.incoming.removeAll { $0.from == uid }
            if !world.blocked.contains(uid) { world.blocked.append(uid) }
        }
    }

    func unblock(_ uid: String) async throws {
        change { $0.blocked.removeAll { $0 == uid } }
    }

    /// Reports go nowhere in the demo: they only succeed.
    func report(_ uid: String, kind: ReportKind) async throws {}
    func reportComment(_ commentId: String, by authorUid: String, on key: NightKey) async throws {}
    func reportPost(_ post: PhotoPost) async throws {}

    func setAvatar(jpeg: Data?) async throws {
        let url = jpeg.map { DemoNetwork.serve($0, as: "avatar-\(UUID().uuidString)") }
        change { $0.profiles[me]?.photoURL = url }
    }
}

// MARK: - FriendsPublishing

/// My own night, as `SharedNightSync` publishes it: lets `AppServices.friendsPublishing`
/// be this world, so my night and its photos show on my feed beside my friends'.
extension DemoSocial: FriendsPublishing {
    func attempt(_ operation: () async throws -> Void) async -> Bool {
        do {
            try await operation()
            return true
        } catch {
            return false
        }
    }

    func writeSharedNight(_ night: SharedNight) async throws {
        change { $0.liveNights[me] = night }
    }

    func deleteSharedNight(startedAt: Date?) async throws {
        change { world in
            guard let live = world.liveNights[me], startedAt.map({ SharedNight.ms($0) == live.startedAtMs }) ?? true
            else { return }
            world.liveNights[me] = nil
        }
    }

    /// Replaces the copy of the same start, keeping its photos and threads.
    func writeEndedSharedNight(_ night: SharedNight) async throws {
        change { world in
            var ended = (world.endedNights[me] ?? []).filter { $0.startedAtMs != night.startedAtMs }
            ended.append(night)
            world.endedNights[me] = ended
        }
    }

    func deleteEndedSharedNight(startedAt: Date) async throws {
        change { $0.endedNights[me]?.removeAll { $0.startedAtMs == SharedNight.ms(startedAt) } }
    }

    func accountCreationDate() -> Date? { joined }

    func writeProfileStats(_ stats: ProfileStats, uid: String) async throws {
        change { $0.stats[uid] = stats }
    }

    func deleteProfileStats(uid: String) async throws {
        change { $0.stats[uid] = nil }
    }
}

// MARK: - SocialService

extension DemoSocial: SocialService {
    /// By username or name, as typed; never limited.
    func searchUsers(query: String) async throws -> [FriendProfile] {
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard typed.count >= 2 else { return [] }
        return world.profiles.values
            .filter { profile in
                profile.uid != me && !world.blocked.contains(profile.uid)
                    && (profile.username.lowercased().hasPrefix(typed)
                        || (profile.name ?? "").lowercased().split(separator: " ").contains { $0.hasPrefix(typed) })
            }
            .sorted { $0.username < $1.username }
            .prefix(20)
            .map { $0 }
    }

    func suggestFriends() async throws -> [PersonSuggestion] {
        world.suggestions.filter { !world.friends.contains($0.profile.uid) && !world.blocked.contains($0.profile.uid) }
    }

    /// The same two people whatever the phone's contacts, with no number matched, so the
    /// Invite list still shows everyone. Never runs out of checks.
    func matchContacts(phones: [String]) async throws -> ContactMatchResult {
        ContactMatchResult(profiles: world.contacts.map { FriendProfileSnapshot($0) }, onTrackSip: [])
    }
}

// MARK: - ActivityService

extension DemoSocial: ActivityService {
    func watchSeenAt(uid: String, _ update: @escaping (ListenerUpdate<Date?>) -> Void) -> ListenerWatch {
        listen({ $0.seenAt }) { update(.value($0)) }
    }

    func watchItems(uid: String, limit: Int,
                    _ update: @escaping (ListenerUpdate<[ActivityItem]>) -> Void) -> ListenerWatch {
        listen({ Array($0.activity.sorted { $0.at > $1.at }.prefix(limit)) }) { update(.value($0)) }
    }

    func markOpened(uid: String, itemId: String) {
        change { world in
            guard let index = world.activity.firstIndex(where: { $0.id == itemId }) else { return }
            world.activity[index].opened = true
        }
    }

    func markSeen(uid: String, completion: (@MainActor @Sendable () -> Void)?) {
        change { $0.seenAt = Date() }
        guard let completion else { return }
        Task { completion() }
    }
}

// MARK: - ThreadService

extension DemoSocial: ThreadService {
    func watchSummary(_ key: NightKey, _ update: @escaping (ListenerUpdate<ThreadSummary>) -> Void) -> ListenerWatch {
        listen({ DemoSocial.summary(of: $0.threads[key.id] ?? DemoThread()) }) { update(.value($0)) }
    }

    func watchReaction(_ key: NightKey, uid: String,
                       _ update: @escaping (ListenerUpdate<Reaction?>) -> Void) -> ListenerWatch {
        listen({ $0.threads[key.id]?.reactions.last { $0.uid == uid }?.reaction }) { update(.value($0)) }
    }

    func react(_ key: NightKey, reaction: Reaction?) async throws -> Reaction? {
        change { world in
            var thread = world.threads[key.id] ?? DemoThread()
            thread.reactions.removeAll { $0.uid == me }
            if let reaction { thread.reactions.append((uid: me, reaction: reaction)) }
            world.threads[key.id] = thread
        }
        return reaction
    }

    /// Answers with an empty username, as the server does.
    func addComment(_ key: NightKey, text: String) async throws -> ThreadComment {
        let mine = FriendProfile(uid: me, username: myUsername, avatarColor: "")
        let comment = DemoSocial.comment(text, by: mine, at: Date(), people: Array(world.profiles.values))
        change { $0.threads[key.id, default: DemoThread()].comments.append(comment) }
        var answer = comment
        answer.username = ""
        return answer
    }

    func deleteComment(_ key: NightKey, id: String) async throws {
        change { $0.threads[key.id]?.comments.removeAll { $0.id == id } }
    }

    /// Without anyone I blocked, as the server filters it.
    func thread(_ key: NightKey) async throws -> ThreadContents {
        let thread = world.threads[key.id] ?? DemoThread()
        let reactions = thread.reactions.filter { !world.blocked.contains($0.uid) }
            .map { (uid: $0.uid, username: world.profiles[$0.uid]?.username ?? "", reaction: $0.reaction) }
        return (reactions: reactions, comments: thread.comments.filter { !world.blocked.contains($0.uid) })
    }

    func isUnavailable(_ error: Error) -> Bool { false }

    /// The `night_threads` summary doc the server keeps: counts, reactors oldest first, and
    /// the three newest comments.
    private static func summary(of thread: DemoThread) -> ThreadSummary {
        var summary = ThreadSummary()
        for entry in thread.reactions {
            summary.counts = ReactionMath.apply(counts: summary.counts, old: nil, new: entry.reaction)
        }
        summary.reactors = thread.reactions.map(\.uid)
        summary.commentCount = thread.comments.count
        summary.latest = Array(thread.comments.suffix(3))
        return summary
    }
}

// MARK: - PhotoService

extension DemoSocial: PhotoService {
    /// Idempotent by photo id, as `postNightPhoto` is.
    func post(_ payload: PostPayload) async throws -> PhotoPost? {
        if let stored = try await stored(startedAt: payload.startedAt, photoId: payload.photoId) { return stored }
        let post = PhotoPost(
            id: payload.photoId, owner: me, startedAt: payload.startedAt, takenAt: payload.takenAt,
            mainURL: DemoNetwork.serve(payload.mainJpeg, as: "posted-\(payload.photoId)"),
            insetURL: payload.insetJpeg.map { DemoNetwork.serve($0, as: "posted-\(payload.photoId)-inset") },
            drinkName: payload.drinkName, drinkIcon: payload.drinkIcon, drinkNumber: payload.drinkNumber,
            bac: payload.bac)
        change { $0.photos[NightKey(owner: me, startedAt: payload.startedAt).id, default: []].append(post) }
        return post
    }

    func delete(startedAt: Int64, photoId: String) async throws {
        change { $0.photos[NightKey(owner: me, startedAt: startedAt).id]?.removeAll { $0.id == photoId } }
    }

    func stored(startedAt: Int64, photoId: String) async throws -> PhotoPost? {
        try await photo(owner: me, startedAt: startedAt, photoId: photoId)
    }

    func watchPhotos(owner: String, startedAt: Int64, limit: Int,
                     _ update: @escaping (ListenerUpdate<[PhotoPost]>) -> Void) -> ListenerWatch {
        let night = NightKey(owner: owner, startedAt: startedAt).id
        return listen({ world in
            Array((world.photos[night] ?? []).sorted { $0.takenAt > $1.takenAt }.prefix(limit))
        }) { update(.value($0)) }
    }

    func photo(owner: String, startedAt: Int64, photoId: String) async throws -> PhotoPost? {
        world.photos[NightKey(owner: owner, startedAt: startedAt).id]?.first { $0.id == photoId }
    }
}
