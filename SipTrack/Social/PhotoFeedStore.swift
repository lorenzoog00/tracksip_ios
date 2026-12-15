import Foundation
import UIKit
import Combine
import FirebaseFirestore

/// One photo on the feed, with the night it was posted to and who posted it.
nonisolated struct PhotoFeedItem: Identifiable, Equatable {
    var profile: FriendProfile
    var night: SharedNight
    var post: PhotoPost
    /// Posted by me, from one of my own nights.
    var isMine: Bool

    var id: String { post.id }

    /// The photo's own thread: `{owner}_{startedAt}_{photoId}`.
    var threadKey: NightKey {
        NightKey(owner: post.owner, startedAt: post.startedAt, photoId: post.id)
    }
}

nonisolated enum PhotoFeedOrdering {
    /// How long after its end a friend's night still shows in the live row.
    static let recentWindow: TimeInterval = 86_400

    /// Every post of the nights still shown, newest `takenAt` first. `posts` is keyed by
    /// night (`"{owner}_{startedAt}"`, a `FeedItem`'s id), so a night that moves from the
    /// main doc to its ended copy keeps its photos; posts of a night no longer listed are
    /// left out. Hidden (reported) posts and blocked owners are dropped.
    static func items(
        posts: [String: [PhotoPost]],
        nights: [FeedItem],
        mine: [FeedItem],
        hidden: Set<String>,
        blocked: Set<String>
    ) -> [PhotoFeedItem] {
        var result: [PhotoFeedItem] = []
        var seenNights = Set<String>()
        var seenPosts = Set<String>()
        let sources: [(item: FeedItem, isMine: Bool)] =
            mine.map { (item: $0, isMine: true) } + nights.map { (item: $0, isMine: false) }
        for source in sources {
            let night = source.item
            guard seenNights.insert(night.id).inserted,
                  !blocked.contains(night.profile.uid) else { continue }
            for post in posts[night.id] ?? [] {
                guard !hidden.contains(post.id), seenPosts.insert(post.id).inserted else { continue }
                result.append(PhotoFeedItem(profile: night.profile, night: night.night,
                                            post: post, isMine: source.isMine))
            }
        }
        return result.sorted { a, b in
            if a.post.takenAt != b.post.takenAt { return a.post.takenAt > b.post.takenAt }
            return a.post.id < b.post.id
        }
    }

    /// The row of friends above the photos: live nights first (latest start first), then
    /// nights that ended in the last 24 hours (latest end first). One entry per friend,
    /// their live night when they have one. Expired nights are left out.
    static func liveRow(nights: [FeedItem], now: Date) -> [FeedItem] {
        let live = nights
            .filter { $0.night.isLive(now: now) }
            .sorted { a, b in
                if a.night.startedAt != b.night.startedAt { return a.night.startedAt > b.night.startedAt }
                return a.id < b.id
            }
        let ended = nights
            .filter { item in
                guard let end = item.night.endedAt else { return false }
                return item.night.expiresAt > now && now.timeIntervalSince(end) <= Self.recentWindow
            }
            .sorted { a, b in
                let aEnd = a.night.endedAt ?? .distantPast
                let bEnd = b.night.endedAt ?? .distantPast
                if aEnd != bEnd { return aEnd > bEnd }
                return a.id < b.id
            }
        var seen = Set<String>()
        return (live + ended).filter { seen.insert($0.profile.uid).inserted }
    }

    /// Whether the feed may say "No photos yet" (from friends): friends' nights are
    /// known, and the photo listener of every friend night shown has answered at least once
    /// (a failure counts). Until then an empty feed may just be still loading.
    static func friendPhotosLoaded(nightsKnown: Bool, friendNights: Set<String>, answered: Set<String>) -> Bool {
        nightsKnown && friendNights.isSubset(of: answered)
    }

    /// The listener's posts with my posts the server has confirmed but the listener hasn't
    /// brought yet (`PhotoPostCenter.confirmed`), each under its night and once.
    static func adding(confirmed: [PhotoPost], to posts: [String: [PhotoPost]]) -> [String: [PhotoPost]] {
        var result = posts
        for post in confirmed {
            let key = NightKey(owner: post.owner, startedAt: post.startedAt).id
            if result[key]?.contains(where: { $0.id == post.id }) == true { continue }
            result[key, default: []].append(post)
        }
        return result
    }

    /// My posts on their way, oldest first: the queue's, then those posted but not yet
    /// delivered by the feed (`PhotoPostCenter.awaitingFeed`), each once.
    static func onTheirWay(pending: [QueuedPost], awaitingFeed: [QueuedPost]) -> [QueuedPost] {
        let queued = Set(pending.map(\.photoId))
        return (pending + awaitingFeed.filter { !queued.contains($0.photoId) }).sorted { a, b in
            if a.takenAt != b.takenAt { return a.takenAt < b.takenAt }
            return a.photoId < b.photoId
        }
    }

    /// How long a failed post of the running night keeps its full "Couldn't post" card.
    static let failedCardWindow: TimeInterval = 12 * 3600

    /// Whether a post that couldn't post folds into the compact "N photos didn't post" row
    /// instead of keeping a full card at the top of the hub: its night is no longer the
    /// running one, or it is more than 12 hours old. Posting ones never fold.
    static func collapses(_ post: QueuedPost, activeEventId: String?, now: Date) -> Bool {
        guard post.state == .failed else { return false }
        guard post.eventId == activeEventId else { return true }
        return now.timeIntervalSince(post.takenAt) > failedCardWindow
    }

    /// My posts on their way split into full cards (in their order) and the failures that
    /// fold into the compact row.
    static func splitPending(_ pending: [QueuedPost], activeEventId: String?,
                             now: Date) -> (cards: [QueuedPost], collapsed: [QueuedPost]) {
        var cards: [QueuedPost] = []
        var collapsed: [QueuedPost] = []
        for post in pending {
            if collapses(post, activeEventId: activeEventId, now: now) {
                collapsed.append(post)
            } else {
                cards.append(post)
            }
        }
        return (cards: cards, collapsed: collapsed)
    }
}

/// What the compact row of photos that didn't post says.
nonisolated enum FailedPostsCopy {
    /// "1 photo didn't post", "3 photos didn't post".
    static func title(count: Int) -> String {
        count == 1 ? "1 photo didn't post" : "\(count) photos didn't post"
    }
}

/// The heading over the row of friends' nights.
nonisolated enum LiveNowHeading {
    /// "Live now" while at least one night in the row is live; "Out earlier" when every
    /// night shown has ended. Ended nights stay in the row for a day, so "tonight" would
    /// be wrong by the next afternoon.
    static func title(anyLive: Bool) -> String {
        anyLive ? "Live now" : "Out earlier"
    }
}

/// One night whose photos are listened to.
private nonisolated struct PhotoNightTarget: Equatable {
    let owner: String
    /// The shared night's `started_at` in ms.
    let startedAt: Int64
}

/// The photo listeners by night key. Removes any still attached when it goes (with its
/// store), so a store dropped with its view never leaves one running.
private nonisolated final class PhotoListenerBag {
    private var registrations: [String: ListenerRegistration] = [:]

    var keys: [String] { Array(registrations.keys) }

    func contains(_ key: String) -> Bool { registrations[key] != nil }

    func set(_ registration: ListenerRegistration, for key: String) {
        registrations[key]?.remove()
        registrations[key] = registration
    }

    func remove(_ key: String) {
        registrations[key]?.remove()
        registrations[key] = nil
    }

    func removeAll() {
        registrations.values.forEach { $0.remove() }
        registrations = [:]
    }

    deinit {
        registrations.values.forEach { $0.remove() }
    }
}

/// The photos of every night FriendsStore shows, friends' and mine, newest first. One
/// listener per night (`night_photos/{uid}/nights/{startedAt}/photos`, the newest 50);
/// the rules allow it only while that night is visible, so the nights come from
/// FriendsStore and a listener goes when its night leaves. Owned by `SocialRootView`,
/// which calls `start(friends:)`; from then on FriendsStore's `$feed`, `$myNights`,
/// `$myProfile` and `$nightsKnown` drive it through Combine.
@MainActor
final class PhotoFeedStore: ObservableObject {
    /// Posted photos, newest first. Never includes my queued posts.
    @Published private(set) var items: [PhotoFeedItem] = []
    /// My posts still waiting, uploading or failed ("Posting…", "Couldn't post"), oldest
    /// first, without any the listeners already show as posted. Includes posts that went
    /// through but haven't been delivered yet, so a card never blinks out before its posted
    /// one shows. Empty while signed out.
    @Published private(set) var myPending: [QueuedPost] = []
    /// Those of `myPending` that have posted, but whose answer couldn't be read: their
    /// cards say "Posted" until the listener brings the post.
    @Published private(set) var myPostedAwaiting: Set<String> = []
    /// Friends' nights are known and every one's photos have answered once: only then may
    /// the feed say it has no photos from friends. Stays true until the account changes.
    @Published private(set) var friendPhotosLoaded = false

    /// Newest posts listened to per night.
    private static let pageSize = 50
    /// A denied listener is most often a night that just expired (dropped from
    /// FriendsStore soon after) or my own night not on the server yet (a quick retry
    /// fixes it); back off after that.
    private static let retryDelays: [UInt64] = [10, 120, 300, 900]

    private weak var friends: FriendsStore?
    private var cancellables: Set<AnyCancellable> = []

    /// The signed-in uid the listeners belong to.
    private var uid: String?
    /// Bumped by every account change so a late callback from an old account is dropped.
    private var session = 0

    /// Friends' nights and mine, as FriendsStore last published them.
    private var nights: [FeedItem] = []
    private var mine: [FeedItem] = []
    private var blocked: Set<String> = []
    /// Reported posts, kept per uid.
    private var hidden: Set<String> = []
    /// `PhotoPostCenter.pending` with its `awaitingFeed`, as last published.
    private var centerPending: [QueuedPost] = []
    /// `PhotoPostCenter.awaitingFeed`'s ids, as last published.
    private var centerAwaiting: Set<String> = []
    /// `PhotoPostCenter.confirmed`: my posts as the server answered, until the listener
    /// brings them.
    private var centerConfirmed: [PhotoPost] = []
    /// FriendsStore's `nightsKnown` as last published.
    private var nightsKnown = false
    /// Nights whose photo listener has answered at least once (posts or a failure).
    private var answered: Set<String> = []

    /// The nights listened to now, by night key.
    private var watched: [String: PhotoNightTarget] = [:]
    private let listeners = PhotoListenerBag()
    /// Which attach of each night's listener is current.
    private var tokens: [String: UUID] = [:]
    /// Delivered posts by night key, newest first.
    private var posts: [String: [PhotoPost]] = [:]
    /// Per-night back-off for listeners the server denied.
    private var retries: [String: Task<Void, Never>] = [:]
    private var failures: [String: Int] = [:]

    private var db: Firestore { Firestore.firestore() }

    // MARK: - Lifecycle

    /// Follows `friends` from now on. Safe to call on every appearance: only the first
    /// call subscribes.
    func start(friends: FriendsStore) {
        guard self.friends !== friends else { return }
        reset(uid: nil)
        self.friends = friends
        cancellables = []

        // @Published sends the new values before they are stored, so the uid and the
        // blocks are read off FriendsStore, which has set them by then.
        Publishers.CombineLatest4(friends.$feed, friends.$myNights, friends.$myProfile, friends.$nightsKnown)
            .sink { [weak self] feed, mine, _, nightsKnown in
                guard let self, let store = self.friends else { return }
                self.nightsKnown = nightsKnown
                self.update(uid: store.currentUid, nights: feed, mine: mine,
                            blocked: store.blockedUidSet)
            }
            .store(in: &cancellables)

        let center = PhotoPostCenter.shared
        Publishers.CombineLatest3(center.$pending, center.$awaitingFeed, center.$confirmed)
            .sink { [weak self] pending, awaiting, confirmed in
                guard let self else { return }
                self.centerPending = PhotoFeedOrdering.onTheirWay(pending: pending, awaitingFeed: awaiting)
                self.centerAwaiting = Set(awaiting.map(\.photoId))
                self.centerConfirmed = confirmed
                self.rebuild()
                self.traceFeed()
            }
            .store(in: &cancellables)

        NotificationCenter.default
            .publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in self?.reattachDeadListeners() }
            .store(in: &cancellables)
    }

    /// Pull to refresh: every dead photo listener is attached again now instead of waiting
    /// out its back-off, and my waiting posts go now. Async for `.refreshable`, whose
    /// action is a nonisolated async closure that has to await the main actor.
    func refresh() async {
        reattachDeadListeners()
        PhotoPostCenter.shared.makeDueNow()
    }

    /// Hides a reported post at once, and on this phone for this account from now on.
    func hide(_ postId: String) {
        guard hidden.insert(postId).inserted else { return }
        if let uid {
            UserDefaults.standard.set(Array(hidden).sorted(), forKey: Self.hiddenKey(uid: uid))
        }
        rebuild()
    }

    /// Whether this post was reported from this phone, for this account (`hide`): opening it
    /// from the bell never brings it back.
    func isHidden(_ postId: String) -> Bool {
        hidden.contains(postId)
    }

    private func update(uid newUid: String?, nights newNights: [FeedItem], mine newMine: [FeedItem],
                        blocked newBlocked: Set<String>) {
        if newUid != uid { reset(uid: newUid) }
        let signedIn = uid != nil
        nights = signedIn ? newNights : []
        mine = signedIn ? newMine : []
        blocked = newBlocked
        syncListeners()
        rebuild()
    }

    /// A new account (or none): every listener and post goes, and that account's hidden
    /// posts are read.
    private func reset(uid newUid: String?) {
        session &+= 1
        listeners.removeAll()
        tokens = [:]
        retries.values.forEach { $0.cancel() }
        retries = [:]
        failures = [:]
        watched = [:]
        posts = [:]
        answered = []
        friendPhotosLoaded = false
        nights = []
        mine = []
        uid = newUid
        if let newUid {
            hidden = Set(UserDefaults.standard.stringArray(forKey: Self.hiddenKey(uid: newUid)) ?? [])
        } else {
            hidden = []
        }
    }

    private static func hiddenKey(uid: String) -> String {
        "hiddenPhotoPosts.\(uid)"
    }

    private func rebuild() {
        let shown = uid == nil ? posts : PhotoFeedOrdering.adding(confirmed: centerConfirmed, to: posts)
        let next = PhotoFeedOrdering.items(posts: shown, nights: nights, mine: mine,
                                           hidden: hidden, blocked: blocked)
        if next != items { items = next }
        // What the feed shows, not what it has: a post of a night not listed yet is on no
        // posted card, so its entry keeps standing in for it.
        let inFeed = Set(next.map(\.post.id))
        let queued: [QueuedPost] = uid == nil ? [] : centerPending.filter { !inFeed.contains($0.photoId) }
        if queued != myPending { myPending = queued }
        let awaiting = uid == nil ? [] : centerAwaiting.intersection(queued.map(\.photoId))
        if awaiting != myPostedAwaiting { myPostedAwaiting = awaiting }
        if !friendPhotosLoaded, uid != nil {
            let mineKeys = Set(mine.map(\.id))
            let friendNights = Set(watched.keys).subtracting(mineKeys)
            if PhotoFeedOrdering.friendPhotosLoaded(nightsKnown: nightsKnown, friendNights: friendNights,
                                                    answered: answered) {
                friendPhotosLoaded = true
            }
        }
    }

    /// My posts on their way as the feed has them, for `PostTrace`: each one's state and
    /// whether the feed shows it posted (+), my nights, and the ones listened to.
    private func traceFeed() {
        guard PostTrace.enabled, uid != nil else { return }
        let shown = Set(items.map(\.post.id))
        let center = centerPending
            .map { "\(PostTrace.short($0.photoId)):\($0.state.rawValue):\($0.attempts)\(shown.contains($0.photoId) ? "+" : "-")" }
            .joined(separator: ",")
        let cards = myPending.map { PostTrace.short($0.photoId) }.joined(separator: ",")
        let confirmedIds = centerConfirmed
            .map { "\(PostTrace.short($0.id))\(shown.contains($0.id) ? "+" : "-")" }
            .joined(separator: ",")
        let mineNights = mine.map { "\($0.night.startedAtMs)" }.joined(separator: ",")
        let listening = watched.values.filter { $0.owner == uid }.map { "\($0.startedAt)" }.joined(separator: ",")
        PostTrace.log("feed", "queue=[\(center)] cards=[\(cards)] postedCards=\(myPostedAwaiting.count) "
            + "confirmed=[\(confirmedIds)] mine=[\(mineNights)] listening=[\(listening)]")
    }

    // MARK: - Listeners

    /// One listener per unexpired night of mine or of a friend I haven't blocked. Nights
    /// that left FriendsStore lose their listener, retry and posts.
    private func syncListeners() {
        var wanted: [String: PhotoNightTarget] = [:]
        if uid != nil {
            let now = Date()
            for item in mine + nights where item.night.expiresAt > now && !blocked.contains(item.profile.uid) {
                wanted[item.id] = PhotoNightTarget(owner: item.profile.uid, startedAt: item.night.startedAtMs)
            }
        }
        for key in listeners.keys where wanted[key] == nil {
            listeners.remove(key)
            tokens[key] = nil
        }
        for key in Array(retries.keys) where wanted[key] == nil {
            retries[key]?.cancel()
            retries[key] = nil
        }
        failures = failures.filter { wanted[$0.key] != nil }
        posts = posts.filter { wanted[$0.key] != nil }
        answered = answered.filter { wanted[$0] != nil }
        watched = wanted
        let s = session
        for (key, target) in wanted where !listeners.contains(key) && retries[key] == nil {
            attach(key, target: target, session: s)
        }
    }

    private func attach(_ key: String, target: PhotoNightTarget, session s: Int) {
        // A callback already queued by the listener this replaces must not touch the new one.
        let token = UUID()
        tokens[key] = token
        let registration = db.collection("night_photos").document(target.owner)
            .collection("nights").document(String(target.startedAt))
            .collection("photos")
            .order(by: "taken_at", descending: true)
            .limit(to: Self.pageSize)
            .addSnapshotListener { [weak self] snap, error in
                let failed = error != nil || snap == nil
                let delivered = (snap?.documents ?? []).compactMap { doc in
                    PhotoPost.parse(doc.data(), id: doc.documentID,
                                    owner: target.owner, startedAt: target.startedAt)
                }
                Task { @MainActor [weak self] in
                    guard let self, self.session == s, self.tokens[key] == token else { return }
                    self.apply(delivered, failed: failed, key: key, target: target, session: s)
                }
            }
        listeners.set(registration, for: key)
    }

    private func apply(_ delivered: [PhotoPost], failed: Bool, key: String,
                       target: PhotoNightTarget, session s: Int) {
        answered.insert(key)
        if target.owner == uid {
            PostTrace.log("photos", "night=\(target.startedAt) count=\(delivered.count) failed=\(failed)")
        }
        if failed {
            // Unreadable means the night isn't visible (just expired, or hidden): nothing
            // to show, like FriendsStore's night listener. The dead listener is tried
            // again later in case the night is still there.
            listeners.remove(key)
            tokens[key] = nil
            posts[key] = nil
            retry(key, session: s)
        } else {
            failures[key] = nil
            posts[key] = delivered
            // A queued or failed post of mine that shows up here did post.
            if target.owner == uid {
                PhotoPostCenter.shared.reconcile(with: delivered)
            }
        }
        rebuild()
    }

    /// One retry per night, with growing delays, while the night is still listed.
    private func retry(_ key: String, session s: Int) {
        guard retries[key] == nil else { return }
        let count = (failures[key] ?? 0) + 1
        failures[key] = count
        let delay = Self.retryDelays[min(count - 1, Self.retryDelays.count - 1)]
        retries[key] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard !Task.isCancelled, let self, self.session == s else { return }
            self.retries[key] = nil
            guard let target = self.watched[key], !self.listeners.contains(key) else { return }
            self.attach(key, target: target, session: s)
        }
    }

    /// Back to the foreground: try every dead listener now instead of waiting out its back-off.
    private func reattachDeadListeners() {
        guard uid != nil else { return }
        retries.values.forEach { $0.cancel() }
        retries = [:]
        let s = session
        for (key, target) in watched where !listeners.contains(key) {
            attach(key, target: target, session: s)
        }
    }
}
