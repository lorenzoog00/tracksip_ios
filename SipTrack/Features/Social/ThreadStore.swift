import Foundation
import Observation

/// Reactions and comments on one photo. Listens to the summary doc and to my own reaction
/// doc; the full thread comes from `refresh()`. Reacting and commenting are optimistic and
/// roll back with a notice on failure. Everything it asks of the backend goes through its
/// `ThreadService`.
///
/// One store per photo, shared through `cache`, so the feed card and the comment sheet
/// show the same state.
@MainActor
@Observable
final class ThreadStore {
    static var cache: [NightKey: ThreadStore] = [:]
    /// The backend of the stores `store(for:)` makes. `AppContainer` sets the app's; until
    /// then (a preview, a screenshot test) nobody is signed in and every store is inert.
    static var service: any ThreadService = NoThreadService()

    /// The cached store for this photo, for whoever is signed in.
    static func store(for key: NightKey) -> ThreadStore {
        store(for: key, myUid: service.currentUid() ?? "")
    }

    /// The cached store for this photo, created on first use. A store from another
    /// account (after a sign-out) is replaced. With no signed-in user (an empty uid)
    /// the store is inert and uncached: it never reaches the backend.
    static func store(for key: NightKey, myUid: String) -> ThreadStore {
        guard !myUid.isEmpty else {
            return ThreadStore(key: key, myUid: "", service: service, notify: NoticeCenter.showFailure)
        }
        if let existing = cache[key], existing.myUid == myUid { return existing }
        cache[key]?.stop()
        let store = ThreadStore(key: key, myUid: myUid, service: service, notify: NoticeCenter.showFailure)
        cache[key] = store
        return store
    }

    /// Sign-out: stop and forget every store.
    static func clearCache() {
        cache.values.forEach { $0.stop() }
        cache = [:]
    }

    let key: NightKey
    let myUid: String
    /// Shown on my pending comments until the server confirms them.
    var myUsername = ""

    /// Counts include my optimistic reaction.
    private(set) var summary = ThreadSummary()
    private(set) var myReaction: Reaction?
    /// Oldest first; my unconfirmed comments last, flagged `isPending`.
    private(set) var comments: [ThreadComment] = []
    /// Whether `comments` is the whole thread yet. Until it is, an empty list doesn't mean
    /// nobody has commented.
    private(set) var load: ThreadLoad = .loading
    /// Usernames of everyone else who reacted, oldest first. "you" is up to the view
    /// (from `myReaction`).
    private(set) var reactedNames: [String] = []

    /// `comments`, or what is known of them while the thread loads.
    var shownComments: [ThreadComment] {
        load.comments(thread: comments, latest: summary.latest)
    }

    var isOwnNight: Bool { key.owner == myUid }
    /// False for the inert store made with no signed-in user.
    var hasUser: Bool { !myUid.isEmpty }

    /// The server said this photo is gone or not ours to see (`getNightThread`
    /// answered not-found or permission-denied): the sheet says so instead of
    /// showing an empty thread with a working composer.
    private(set) var isUnavailable = false

    private let service: any ThreadService
    /// Says why a reaction, a comment or a delete failed: a notice, in the app.
    private let notify: (_ title: String, _ message: String) -> Void

    /// What the server last said: the summary doc and my reaction doc.
    @ObservationIgnored private var serverSummary = ThreadSummary()
    @ObservationIgnored private var serverReaction: Reaction?
    /// Reaction calls in flight; the latest one decides `myReaction` when it returns.
    @ObservationIgnored private var reactSeq = 0
    @ObservationIgnored private var reactInFlight = 0
    /// The newest call whose answer is in `serverReaction`; an older answer that
    /// returns late must not overwrite a newer one.
    @ObservationIgnored private var lastAppliedSeq = 0

    @ObservationIgnored private var summaryWatch: ListenerWatch?
    @ObservationIgnored private var reactionWatch: ListenerWatch?
    /// Bumped by every attach/detach so a late update from a removed listener is dropped.
    @ObservationIgnored private var generation = 0
    /// Views on screen that hold this store (`hold()`). Its listeners run while there is one.
    @ObservationIgnored private var holders = 0
    /// Re-attaching the summary listener after the backend ended it: the wait before the
    /// next try (doubling up to a minute) and how many tries are left before waiting
    /// for the next `hold()` (a view appearing again). The wait is counted on `clock`.
    @ObservationIgnored private var summaryRetryDelay: Duration = .seconds(2)
    @ObservationIgnored private var summaryRetriesLeft = 0
    private static let summaryRetries = 6
    @ObservationIgnored private let clock: any Clock<Duration>

    /// Bumped whenever a send or delete finishes, so a `refresh()` that was already
    /// loading (and may predate it) throws its answer away.
    @ObservationIgnored private var mutations = 0
    /// Comments with a delete in flight; a refresh must not bring them back.
    @ObservationIgnored private var deleting: Set<String> = []

    init(key: NightKey, myUid: String, service: any ThreadService,
         clock: any Clock<Duration> = ContinuousClock(),
         notify: @escaping (_ title: String, _ message: String) -> Void) {
        self.key = key
        self.clock = clock
        self.myUid = myUid
        self.service = service
        self.notify = notify
    }

    // MARK: - Lifecycle

    /// A view showing this store came on screen: the listeners run (again) until every
    /// view that held it has let go (`release()`). A summary listener the backend has ended
    /// (and the retries gave up on) attaches again.
    func hold() {
        holders += 1
        attach()
    }

    /// A view that held this store left the screen. Once none is left, its listeners stop.
    /// What they last delivered stays, so a view that comes back shows it at once while
    /// `hold()` catches up.
    func release() {
        holders = max(0, holders - 1)
        guard holders == 0 else { return }
        detach()
    }

    func stop() {
        detach()
    }

    private func attach() {
        guard hasUser, summaryWatch == nil else { return }
        // Also cancels a pending retry and drops a reaction listener left from before.
        detach()
        let g = generation
        summaryRetryDelay = .seconds(2)
        summaryRetriesLeft = Self.summaryRetries
        attachSummaryListener(generation: g)
        attachReactionListener(generation: g)
    }

    private func detach() {
        generation &+= 1
        summaryWatch?.cancel()
        summaryWatch = nil
        reactionWatch?.cancel()
        reactionWatch = nil
    }

    private func attachSummaryListener(generation g: Int) {
        guard summaryWatch == nil, generation == g else { return }
        summaryWatch = service.watchSummary(key) { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self, self.generation == g else { return }
                guard case .value(let summary) = update else {
                    // The backend has ended this listener: the night expired, we were
                    // unfriended, or a denial was transient. Keep what is shown, forget
                    // the listener and try again in a while.
                    self.summaryWatch?.cancel()
                    self.summaryWatch = nil
                    self.retrySummaryListener(generation: g)
                    return
                }
                self.summaryRetryDelay = .seconds(2)
                self.summaryRetriesLeft = Self.summaryRetries
                self.serverSummary = summary
                // The thread is readable, so my reaction doc is too: attach its
                // listener again if a denial ended it.
                self.attachReactionListener(generation: g)
                self.publishSummary()
            }
        }
    }

    /// Tries the summary listener again after a back-off, a few times; after that
    /// the next `hold()` does.
    private func retrySummaryListener(generation g: Int) {
        guard summaryRetriesLeft > 0 else { return }
        summaryRetriesLeft -= 1
        let delay = summaryRetryDelay
        summaryRetryDelay = min(delay * 2, .seconds(60))
        Task { @MainActor [weak self, clock] in
            try? await clock.sleep(for: delay)
            guard let self, self.generation == g else { return }
            self.attachSummaryListener(generation: g)
        }
    }

    /// My own reaction doc. At most one listener: a live one is kept, a denied one is
    /// dropped when it ends so the next summary update can try again. The rules allow it
    /// while the night is visible, like the summary.
    private func attachReactionListener(generation g: Int) {
        guard reactionWatch == nil, generation == g else { return }
        reactionWatch = service.watchReaction(key, uid: myUid) { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self, self.generation == g else { return }
                guard case .value(let reaction) = update else {
                    // The backend has ended this listener; forget it.
                    self.reactionWatch?.cancel()
                    self.reactionWatch = nil
                    return
                }
                self.serverReaction = reaction
                if self.reactInFlight == 0 { self.myReaction = self.serverReaction }
                self.publishSummary()
            }
        }
    }

    /// Server counts, adjusted for a reaction of mine the server has not reported yet.
    private func publishSummary() {
        var next = serverSummary
        if myReaction != serverReaction {
            next.counts = ReactionMath.apply(counts: next.counts, old: serverReaction, new: myReaction)
        }
        if summary != next { summary = next }
    }

    // MARK: - Reactions

    /// Tapping my reaction removes it; any other replaces it. The server is sent the
    /// reaction wanted (nil to remove), never a toggle, so a repeated or reordered
    /// call can't flip it.
    func react(_ reaction: Reaction) async {
        guard hasUser, !isUnavailable else { return }
        let target: Reaction? = (myReaction == reaction) ? nil : reaction
        reactSeq &+= 1
        let seq = reactSeq
        reactInFlight += 1
        myReaction = target
        publishSummary()
        do {
            let confirmed = try await service.react(key, reaction: target)
            reactInFlight -= 1
            // The callable's answer is the server's state; don't wait for the listener,
            // which may be dead (see attachReactionListener).
            if seq > lastAppliedSeq {
                lastAppliedSeq = seq
                serverReaction = confirmed
            }
            if seq == reactSeq { myReaction = confirmed }
        } catch {
            reactInFlight -= 1
            if seq == reactSeq { myReaction = serverReaction }
            notify(String(localized: "Couldn't react"), error.localizedDescription)
        }
        publishSummary()
    }

    // MARK: - Comments

    /// Sends a comment, shown pending until the server confirms it. Returns whether
    /// it was sent; on failure the store has already shown why.
    @discardableResult
    func send(_ text: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasUser, !isUnavailable, !trimmed.isEmpty else { return false }
        let pending = CommentSend.pending(trimmed, uid: myUid, username: myUsername, at: Date())
        comments.append(pending)
        defer { mutations &+= 1 }
        do {
            var sent = try await service.addComment(key, text: trimmed)
            sent.uid = myUid
            if sent.username.isEmpty { sent.username = myUsername }
            comments = CommentSend.confirm(sent, pendingId: pending.id, in: comments)
            return true
        } catch {
            comments = CommentSend.rollBack(pending.id, in: comments)
            notify(String(localized: "Couldn't send comment"), error.localizedDescription)
            return false
        }
    }

    /// Removes a comment at once and puts it back if the server refuses. Returns
    /// whether it was deleted.
    @discardableResult
    func delete(_ comment: ThreadComment) async -> Bool {
        guard hasUser, !comment.isPending,
              let index = comments.firstIndex(where: { $0.id == comment.id })
        else { return false }
        comments.remove(at: index)
        deleting.insert(comment.id)
        defer {
            deleting.remove(comment.id)
            mutations &+= 1
        }
        do {
            try await service.deleteComment(key, id: comment.id)
            return true
        } catch {
            if !comments.contains(where: { $0.id == comment.id }) {
                comments.insert(comment, at: min(index, comments.count))
            }
            notify(String(localized: "Couldn't delete comment"), error.localizedDescription)
            return false
        }
    }

    // MARK: - Full thread

    /// Reloads reactions and comments. Silent on failure: it runs on a timer while
    /// the sheet is open, and the last good state stays on screen. An answer that a
    /// send or delete finished during is dropped, since it may predate that change
    /// (bringing a deleted comment back or losing a sent one); the next poll loads
    /// the thread again.
    func refresh() async {
        guard hasUser else { return }
        let started = mutations
        let thread: ThreadContents
        do {
            thread = try await service.thread(key)
        } catch {
            // Gone for good (expired, deleted, unfriended or blocked): say so. Any other
            // failure keeps the last good state.
            if service.isUnavailable(error) { isUnavailable = true }
            if load == .loading { load = .failed }
            return
        }
        isUnavailable = false
        guard mutations == started else { return }
        let pending = comments.filter(\.isPending)
        comments = thread.comments.filter { !deleting.contains($0.id) } + pending
        if load != .loaded { load = .loaded }
        reactedNames = thread.reactions
            .filter { $0.uid != myUid }
            .map { $0.username }
    }
}
