import Foundation
import UIKit
import Combine
import UserNotifications
import FirebaseFirestore

/// The activity bell's live state. Listens to `activity/{uid}` (its `seen_at`: when the
/// bell was last opened) and that inbox's newest rows, mixes in the friend requests
/// `FriendsStore` keeps, and keeps three counts in step with them: the bell's and the
/// Social tab's (`unseenCount`), and the app icon's badge. Starts and stops with sign-in,
/// like `FriendsStore`; the rules themselves are `ActivityFeed`'s.
@MainActor
final class ActivityStore: ObservableObject {
    /// What the list shows, newest first.
    @Published private(set) var rows: [ActivityRow] = []
    /// What came in since the bell was last opened: 0 until the inbox doc has been read
    /// and its rows have answered once, and while the list is open.
    @Published private(set) var unseenCount = 0
    /// While the list is open: the rows of its "New" section.
    @Published private(set) var newIds: Set<String> = []
    /// +1 when an unseen row appears after the first load: the bell's ring.
    @Published private(set) var arrivals = 0

    private let friends: FriendsStore
    private var uid: String?
    /// Bumped by every start/stop so a late Firestore callback from an old account is dropped.
    private var session = 0
    /// nil after a failure, until the app comes back to the front.
    private var inboxListener: ListenerRegistration?
    private var itemsListener: ListenerRegistration?

    /// `seen_at` as last read; nil while the bell was never opened. A failure after a read
    /// keeps it.
    private var seenAt: Date?
    /// The newest rows, parsed; a row this version can't read is left out.
    private var items: [ActivityItem] = []
    /// `activity/{uid}` has answered without an error in this session; a doc that doesn't
    /// exist yet is read too, with no `seen_at`. Until then no row shows, nothing counts or
    /// rings (with no `seen_at`, every pending request would count), and `seen_at` is never
    /// written (it would mark rows nobody saw as seen). A failure after a read keeps it.
    private var inboxRead = false
    /// The rows' listener has answered at least once. A failure counts, with nothing in it.
    private var itemsAnswered = false
    private var loaded: Bool { inboxRead && itemsAnswered }

    /// FriendsStore's, as last published (@Published sends a value before storing it).
    private var requests: [PendingRequest] = []
    private var feed: [FeedItem] = []
    private var myNights: [FeedItem] = []
    private var nightsKnown = false

    /// The list is open.
    private var viewing = false
    /// While it's open: `seen_at` from before it opened, once `sinceKnown`.
    private var since: Date?
    private var sinceKnown = false
    /// Requests accepted on the open list: they say "Friends ✓" until it closes.
    private var kept: [PendingRequest] = []
    /// Senders of the requests declined on the open list: those rows go at once.
    private var declined: Set<String> = []

    /// Every unseen row already rung for (or there at the first load), with its newest `at`.
    private var announced: [String: Date] = [:]
    /// When both listeners first answered.
    private var loadedAt: Date?

    private var cancellables: Set<AnyCancellable> = []

    private var db: Firestore { Firestore.firestore() }

    init(friends: FriendsStore) {
        self.friends = friends
        FirebaseManager.shared.$isSignedIn
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] signedIn in
                guard let self else { return }
                if signedIn, let uid = FirebaseManager.shared.currentUserId() {
                    self.start(uid: uid)
                } else {
                    self.stop()
                }
            }
            .store(in: &cancellables)

        friends.$incomingRequests
            .sink { [weak self] requests in
                guard let self else { return }
                self.requests = requests
                self.rebuild()
            }
            .store(in: &cancellables)
        friends.$feed
            .sink { [weak self] feed in
                guard let self else { return }
                self.feed = feed
                self.rebuild()
            }
            .store(in: &cancellables)
        friends.$myNights
            .sink { [weak self] nights in
                guard let self else { return }
                self.myNights = nights
                self.rebuild()
            }
            .store(in: &cancellables)
        // The blocks themselves are read off `blockedUidSet`, which is set by then.
        friends.$blocked
            .sink { [weak self] _ in self?.rebuild() }
            .store(in: &cancellables)
        friends.$nightsKnown
            .sink { [weak self] known in
                guard let self else { return }
                self.nightsKnown = known
                self.rebuild()
            }
            .store(in: &cancellables)

        // Back in front: nights may have expired meanwhile, and pushes may have put
        // another number on the icon.
        NotificationCenter.default
            .publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.rebuild(setBadge: true) }
            .store(in: &cancellables)
        NotificationCenter.default
            .publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in self?.reattachDeadListeners() }
            .store(in: &cancellables)
        // Away from the app with the list open: what it showed is seen now, should iOS end
        // the app before the list closes.
        NotificationCenter.default
            .publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.writeSeenInBackground() }
            .store(in: &cancellables)
    }

    // MARK: - Lifecycle

    func start(uid: String) {
        if self.uid == uid { return }
        stop()
        self.uid = uid
        attachInbox(uid, session: session)
        attachItems(uid, session: session)
    }

    /// Sign-out: every listener goes, every count is 0, and so is the app badge.
    func stop() {
        let wasSignedIn = uid != nil
        session &+= 1
        inboxListener?.remove()
        inboxListener = nil
        itemsListener?.remove()
        itemsListener = nil
        uid = nil
        seenAt = nil
        items = []
        inboxRead = false
        itemsAnswered = false
        viewing = false
        since = nil
        sinceKnown = false
        kept = []
        declined = []
        announced = [:]
        loadedAt = nil
        rebuild()
        // Only after an account: at launch nobody is signed in here yet, and a launch in
        // the background must not wipe the number the pushes put on the icon.
        if wasSignedIn {
            UNUserNotificationCenter.current().setBadgeCount(0, withCompletionHandler: nil)
        }
    }

    // MARK: - The list

    /// The list opened, or came back from a screen it pushed. What was unseen stays in
    /// "New" while it's open, whatever comes in joins it, and the counts are 0.
    func beginViewing() {
        guard uid != nil else { return }
        if !viewing {
            viewing = true
            since = nil
            sinceKnown = false
        }
        markSeenIfReady()
        rebuild()
    }

    /// The list closed (not for a screen it pushed). `seen_at` is written again, so what
    /// came in while it was open is seen too; "New" and the accepted requests go.
    func endViewing() {
        guard viewing else { return }
        viewing = false
        since = nil
        sinceKnown = false
        kept = []
        declined = []
        writeSeen()
        rebuild()
    }

    /// The app went to the background with the list open: `seen_at` is written as closing
    /// it would, inside a background task so the write leaves the phone before iOS suspends
    /// the app. Left queued until the next launch, it would take that later time and mark
    /// rows nobody saw as seen. The list stays open: "New" and the answered requests are
    /// still there on coming back.
    private func writeSeenInBackground() {
        guard viewing, inboxRead else { return }
        let task = BackgroundWrite("Marking activity seen")
        writeSeen { task.end() }
    }

    /// A row was opened, from the list or from its push: it's no longer unseen. Shown at
    /// once; the write's errors are ignored (the row may be gone, or the rules not deployed).
    func markOpened(_ itemId: String?) {
        // A "/" would name another path, and the SDK traps on a bad one.
        guard let uid, let itemId, !itemId.isEmpty, !itemId.contains("/") else { return }
        if let index = items.firstIndex(where: { $0.id == itemId }) {
            guard !items[index].opened else { return }
            items[index].opened = true
            rebuild()
        }
        db.collection("activity").document(uid).collection("items").document(itemId)
            .updateData(["opened": true], completion: nil)
    }

    /// Accepted on the list: the row says "Friends ✓" at once, until the list closes. A
    /// failed call puts it back.
    func accept(_ request: PendingRequest) async {
        let from = request.profile.uid
        guard uid != nil, !isAnswered(from) else { return }
        let s = session
        kept.append(request)
        rebuild()
        do {
            try await friends.respond(to: from, accept: true)
        } catch {
            guard session == s else { return }
            kept.removeAll { $0.profile.uid == from }
            rebuild()
        }
    }

    /// Declined on the list: the row goes at once. A failed call brings it back.
    func decline(_ request: PendingRequest) async {
        let from = request.profile.uid
        guard uid != nil, !isAnswered(from) else { return }
        let s = session
        declined.insert(from)
        rebuild()
        do {
            try await friends.respond(to: from, accept: false)
        } catch {
            guard session == s else { return }
            declined.remove(from)
            rebuild()
        }
    }

    /// Accepted or declined on the open list.
    private func isAnswered(_ sender: String) -> Bool {
        declined.contains(sender) || kept.contains { $0.profile.uid == sender }
    }

    /// Once the list is open and the inbox doc has been read: keeps the `seen_at` from
    /// before as `since`, then writes the new one. Waiting for the read matters when the
    /// list opens first (from a push at launch): written sooner, the doc would only ever
    /// show the new `seen_at`, and every unopened row would land in "New". A doc that is
    /// never read leaves the list empty and `seen_at` as it was.
    private func markSeenIfReady() {
        guard viewing, !sinceKnown, inboxRead else { return }
        since = seenAt
        sinceKnown = true
        writeSeen()
    }

    /// `seen_at` = the server's time, which the rules require. It is also set here, so the
    /// counts don't wait for the listener to bring the write back. Never before the inbox
    /// doc has been read: until then the list is empty, so closing it saw nothing. `done`
    /// runs on the main actor once the server has the write or it failed, or at once when
    /// nothing is written.
    private func writeSeen(done: (@MainActor @Sendable () -> Void)? = nil) {
        guard let uid, inboxRead else {
            done?()
            return
        }
        seenAt = max(seenAt ?? .distantPast, Date())
        db.collection("activity").document(uid)
            .setData(["seen_at": FieldValue.serverTimestamp()]) { _ in
                // Firestore's callback isn't known to run on the main actor.
                guard let done else { return }
                Task { @MainActor in done() }
            }
    }

    // MARK: - Rows and counts

    /// The rows and the counts, from what the listeners and FriendsStore last said.
    /// `setBadge`: set the app badge even if the number didn't change.
    private func rebuild(setBadge: Bool = false) {
        var next: [ActivityRow] = []
        // No rows until the inbox doc has been read: counted with no `seen_at`, every pending
        // request would be unseen. Social's "N friend requests" row still leads to them.
        if uid != nil, inboxRead {
            // Requests answered on the open list: accepted ones come back through `kept`.
            let answered = declined.union(kept.map(\.profile.uid))
            // Everyone I blocked, even before their profile loads. Who blocked me is the
            // server's job: it deletes the rows both ways and the friendship, so their
            // nights leave `visibleNights` too.
            next = ActivityFeed.rows(items: items,
                                     requests: requests.filter { !answered.contains($0.profile.uid) },
                                     kept: kept,
                                     visibleNights: visibleNights(),
                                     blocked: friends.blockedUidSet)
        }
        if next != rows { rows = next }

        let ids: Set<String>
        if !viewing {
            ids = []
        } else if sinceKnown {
            ids = ActivityFeed.newIds(next, since: since, previous: newIds)
        } else {
            ids = newIds
        }
        if ids != newIds { newIds = ids }

        ringForArrivals(in: next)

        let count = ActivityFeed.unseenCount(next, seenAt: seenAt, loaded: loaded, viewing: viewing)
        let changed = count != unseenCount
        if changed { unseenCount = count }
        if changed || setBadge { syncBadge() }
    }

    /// The nights whose photo rows may show: mine and my friends', unexpired. nil until
    /// FriendsStore knows the nights, so nothing is hidden for not being loaded yet.
    private func visibleNights() -> Set<String>? {
        guard nightsKnown else { return nil }
        let now = Date()
        return Set((feed + myNights).filter { $0.night.expiresAt > now }.map(\.id))
    }

    /// Rings the bell when an unseen row shows that it hasn't rung for: a new row, or one
    /// a newer event brought back. Not for what the first load found, nor for a row older
    /// than that load which only shows later (a request whose sender's profile loads after
    /// the inbox, a photo row whose night was missing for a moment), nor while the list is
    /// open: those are only noted.
    private func ringForArrivals(in shown: [ActivityRow]) {
        guard loaded else { return }
        let firstLoad = loadedAt == nil
        let cutoff = loadedAt ?? Date()
        loadedAt = cutoff
        var rang = false
        for row in shown where ActivityFeed.isUnseen(row, seenAt: seenAt) {
            if let noted = announced[row.id], noted >= row.at { continue }
            announced[row.id] = row.at
            if !firstLoad && !viewing && row.at > cutoff { rang = true }
        }
        if rang { arrivals += 1 }
    }

    /// The app icon shows the bell's number while the app is in front. Away from it the
    /// pushes set it (`aps.badge`), and coming back sets it again.
    private func syncBadge() {
        guard UIApplication.shared.applicationState == .active else { return }
        UNUserNotificationCenter.current().setBadgeCount(unseenCount, withCompletionHandler: nil)
    }

    // MARK: - Listeners

    /// `activity/{uid}`. A pending `serverTimestamp` (this phone just opened or closed the
    /// list) reads as its local estimate, so it counts at once.
    private func attachInbox(_ uid: String, session s: Int) {
        inboxListener?.remove()
        inboxListener = db.collection("activity").document(uid)
            .addSnapshotListener { [weak self] snap, error in
                let failed = error != nil || snap == nil
                let seen = ThreadValue.date(snap?.data(with: .estimate).map(FirestoreValues.decoded)?["seen_at"])
                Task { @MainActor [weak self] in
                    guard let self, self.session == s else { return }
                    self.applyInbox(seen: seen, failed: failed)
                }
            }
    }

    /// `activity/{uid}/items`, the newest `ActivityFeed.listLimit` by `at`.
    private func attachItems(_ uid: String, session s: Int) {
        itemsListener?.remove()
        itemsListener = db.collection("activity").document(uid).collection("items")
            .order(by: "at", descending: true)
            .limit(to: ActivityFeed.listLimit)
            .addSnapshotListener { [weak self] snap, error in
                let failed = error != nil || snap == nil
                let parsed = (snap?.documents ?? []).compactMap { doc in
                    ActivityItem.parse(FirestoreValues.decoded(doc.data()), id: doc.documentID)
                }
                Task { @MainActor [weak self] in
                    guard let self, self.session == s else { return }
                    self.applyItems(parsed, failed: failed)
                }
            }
    }

    /// An answer without an error is a read (`inboxRead`), a doc that doesn't exist yet
    /// included. A failed listener (the rules not deployed yet, say) says nothing on screen
    /// and is dead: it comes back with the app. Failing before any read, the bell stays
    /// empty and without a number; failing after one, it keeps the last `seen_at`.
    private func applyInbox(seen: Date?, failed: Bool) {
        if failed {
            inboxListener?.remove()
            inboxListener = nil
        } else {
            inboxRead = true
            seenAt = seen
        }
        markSeenIfReady()
        rebuild()
    }

    private func applyItems(_ parsed: [ActivityItem], failed: Bool) {
        itemsAnswered = true
        if failed {
            itemsListener?.remove()
            itemsListener = nil
        }
        items = failed ? [] : parsed
        rebuild()
    }

    /// Back in front: a listener that failed (a sign-in still reaching Firestore, or the
    /// rules not deployed yet) tries again.
    private func reattachDeadListeners() {
        guard let uid else { return }
        if inboxListener == nil { attachInbox(uid, session: session) }
        if itemsListener == nil { attachItems(uid, session: session) }
    }
}

/// A UIKit background task around one write: the app keeps running after it leaves the
/// screen until the task ends, so the write reaches the server before iOS suspends it.
/// Ended once, by `end()` or by iOS running out of time, whichever comes first. UIKit keeps
/// the expiration handler, and with it this object, until the task ends.
@MainActor
private final class BackgroundWrite {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) {
            // Not known to run on the main actor: hop, as the listeners do.
            Task { @MainActor in self.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
