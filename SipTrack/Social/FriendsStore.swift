import Foundation
import UIKit
import Combine

enum ReportKind: String {
    case username
    case photo
}

/// Everything the Friends tab shows: my profile, friends, requests, blocks and the feed.
/// Everything it asks of the backend goes through its `FriendsService`; finding people by
/// username through its `SocialService`.
@MainActor
final class FriendsStore: ObservableObject {
    @Published private(set) var myProfile: FriendProfile?
    @Published private(set) var friends: [FriendProfile] = []
    @Published private(set) var incoming: [FriendProfile] = []
    /// `incoming` with when each request was sent (`created_at`), for the activity bell.
    @Published private(set) var incomingRequests: [PendingRequest] = []
    @Published private(set) var outgoing: [FriendProfile] = []
    @Published private(set) var blocked: [FriendProfile] = []
    /// Friends' nights, one item per night: a friend's live night and the ended one
    /// before it both show.
    @Published private(set) var feed: [FeedItem] = []
    /// My own shared nights (the main doc and my unexpired ended copies, one item per
    /// night), shown on top of the feed as "You". Empty while there are none or they
    /// are unreadable (incognito nights are never written).
    @Published private(set) var myNights: [FeedItem] = []
    /// True once the first `public_profiles` snapshot has arrived (even for a missing doc),
    /// so `myProfile == nil` can be told apart from "not loaded yet".
    @Published private(set) var profileLoaded = false
    /// Before that first snapshot: the listener failed, or nothing came within
    /// `profileAnswerTimeout`. Social says "Couldn't connect" instead of "Connecting…"
    /// for good; the listeners keep trying (`retryProfileConnection`). False again the
    /// moment the profile answers.
    @Published private(set) var profileFailed = false
    /// Friends' nights are known: the friends list has loaded, and every friend's profile
    /// lookup and both night listeners (the live doc and the ended copies) have answered at
    /// least once, so an empty `feed` means no nights rather than not loaded yet. Stays
    /// true until sign-out, so a friend added later doesn't hide what is already shown.
    @Published private(set) var nightsKnown = false
    private var friendsListLoaded = false
    private var nightAnswered: Set<String> = []
    private var endedAnswered: Set<String> = []
    /// Friend actions shown on the rows before the server and the listeners
    /// confirm them; read through `rowState(for:)`.
    @Published private(set) var pending = PendingFriendActions()

    var liveCount: Int {
        let now = Date()
        return feed.filter { $0.night.isLive(now: now) }.count
    }

    /// Whether this account can post photos: unknown until my profile has answered, then
    /// whether it has a username.
    var postingIdentity: PostingIdentity {
        guard profileLoaded else { return .unknown }
        return myProfile == nil ? .noUsername : .username
    }

    private weak var appState: AppState?
    /// The app's, through its state: breadcrumbs only.
    private var monitoring: any Monitoring { appState?.monitoring ?? SilentMonitoring() }
    private var uid: String?
    /// Bumped by every start/stop so a late listener callback from an old account is dropped.
    private var session = 0

    /// What a listener of `listeners` is on.
    private enum Listener: Hashable {
        /// My `public_profiles` doc, kept apart so a failed one can be attached again alone.
        case profile
        case friends, incoming, outgoing, blocked
        case myNight, myEnded
        /// A friend's shared night and their ended copies, by uid.
        case night(String), ended(String)
    }

    private let service: any FriendsService
    private let social: any SocialService
    /// Every listener, removed by `stop()` and when the store goes.
    private let listeners = ListenerBag<Listener>()
    /// Sets `profileFailed` when the profile hasn't answered in time.
    private var profileTimeout: Task<Void, Never>?
    /// The next automatic try after a failed profile listener.
    private var profileRetry: Task<Void, Never>?
    /// Failed profile listeners in a row, for the back-off; kept across restarts.
    private var profileFailures = 0
    /// Offline at a first sign-in, the cache has no answer and Firestore sends no error:
    /// the listener just waits. Past this, Social says so (the listener keeps waiting).
    private static let profileAnswerTimeout: UInt64 = 10
    private static let profileRetryDelays: [UInt64] = [3, 10, 30, 60]
    private static let profileAutoRetries = 8
    private var nights: [String: SharedNight] = [:]
    private var mySharedNight: SharedNight?
    /// Per-friend back-off for night listeners the server denied (expired, not yet TTL-deleted).
    private var nightRetries: [String: Task<Void, Never>] = [:]
    private var nightFailures: [String: Int] = [:]
    private static let retryDelays: [UInt64] = [120, 300, 900]

    /// Per friend, the unexpired ended copies (`shared_nights/{fid}/ended`): nights that
    /// ended and were since replaced in the main doc by a newer night.
    private var endedNights: [String: [SharedNight]] = [:]
    private var endedRetries: [String: Task<Void, Never>] = [:]
    private var endedFailures: [String: Int] = [:]
    /// Which attach of each friend's ended listener is current.
    private var endedTokens: [String: UUID] = [:]
    /// A denied ended query is most often one whose bound fell behind the server's
    /// clock, which a prompt re-attach fixes; after that, back off like the main doc.
    private static let endedRetryDelays: [UInt64] = [10, 120, 300, 900]
    /// The rules let a friend list ended copies only with a query bound at or after
    /// the server's request time, so the bound sits this far past the device clock:
    /// a copy within 10 min of expiring is left out, and a device clock up to 10 min
    /// behind still gets through.
    private static let endedQueryMargin: TimeInterval = 600
    private var myEndedToken = UUID()
    private var myEndedNights: [SharedNight] = []

    private var friendUids: [String] = []
    private var incomingUids: [String] = []
    /// When each incoming request was sent, by sender. A request without a readable
    /// `created_at` has none.
    private var incomingDates: [String: Date] = [:]
    private var outgoingUids: [String] = []
    private var blockedUids: [String] = []

    /// The signed-in uid while started; nil after sign-out.
    var currentUid: String? { uid }
    /// Everyone I've blocked, whether or not their profile has loaded.
    var blockedUidSet: Set<String> { Set(blockedUids) }
    /// Called after this account's phone number is added, changed or removed,
    /// since who can be found from contacts depends on it.
    func clearContactCache() {
        guard let owner = service.currentUid() else { return }
        ContactMatchCache.clear(uid: owner)
    }

    private var profiles: [String: FriendProfile] = [:]
    private var resolving: Set<String> = []

    /// Ask for push permission once per signed-in session, when the first request shows up.
    private var askedPushForIncoming = false
    private var authCancellable: AnyCancellable?
    private var foregroundCancellable: AnyCancellable?

    init(appState: AppState, service: any FriendsService = FirebaseFriendsService(),
         social: any SocialService = FirebaseSocialService()) {
        self.appState = appState
        self.service = service
        self.social = social
        authCancellable = service.watchAccount { [weak self] uid in
            guard let self else { return }
            if let uid {
                self.start(uid: uid)
            } else {
                self.stop()
            }
        }
        foregroundCancellable = NotificationCenter.default
            .publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                self?.reattachDeadNightListeners()
                self?.reattachProfileOnForeground()
            }
    }

    // MARK: - Lifecycle

    func start(uid: String) {
        if self.uid == uid { return }
        stop()
        self.uid = uid
        let s = session
        // Signed in: refresh the push token (never prompts).
        Task { await PushRegistration.registerIfAuthorized() }

        attachProfile(uid, session: s)
        armProfileTimeout(session: s)

        listeners.set(service.watchFriends(of: uid) { [weak self] ids in
            Task { @MainActor [weak self] in
                guard let self, self.session == s else { return }
                self.friendUids = ids
                self.friendsListLoaded = true
                self.syncNightListeners(session: s)
                self.resolveProfiles(Set(ids), session: s)
                self.rebuild()
            }
        }, for: .friends)

        listeners.set(service.watchRequests(to: uid) { [weak self] requests in
            Task { @MainActor [weak self] in
                guard let self, self.session == s else { return }
                self.incomingUids = requests.map(\.from)
                self.incomingDates = Self.requestDates(requests)
                self.resolveProfiles(Set(self.incomingUids), session: s)
                self.rebuild()
            }
        }, for: .incoming)

        listeners.set(service.watchRequests(from: uid) { [weak self] ids in
            Task { @MainActor [weak self] in
                guard let self, self.session == s else { return }
                self.outgoingUids = ids
                self.resolveProfiles(Set(ids), session: s)
                self.rebuild()
            }
        }, for: .outgoing)

        listeners.set(service.watchBlocked(by: uid) { [weak self] ids in
            Task { @MainActor [weak self] in
                guard let self, self.session == s else { return }
                self.blockedUids = ids
                self.resolveProfiles(Set(ids), session: s)
                self.rebuild()
            }
        }, for: .blocked)

        attachMyNight(uid, session: s)
        attachMyEnded(uid, session: s)
    }

    /// My `public_profiles` doc. Firestore ends a listener for good with its error, and
    /// ignoring that left Social on "Connecting…" until the app was killed: now a failure
    /// before the first answer says "Couldn't connect" and every listener starts over
    /// after a back-off; one after it changes nothing on screen and only this comes back.
    private func attachProfile(_ uid: String, session s: Int) {
        listeners.set(service.watchMyProfile(uid: uid) { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self, self.session == s else { return }
                guard case .value(let profile) = update else {
                    self.profileListenerFailed(uid: uid, session: s)
                    return
                }
                self.applyMyProfile(profile, syncNight: true)
                self.profileLoaded = true
                self.profileFailed = false
                self.profileFailures = 0
                self.profileTimeout?.cancel()
                self.profileTimeout = nil
                self.profileRetry?.cancel()
                self.profileRetry = nil
                self.appState?.postingIdentity = self.postingIdentity
                // Now it is known whether there is a username: without one, photos
                // still queued are dropped (kept on the phone) before they can post.
                PhotoPostCenter.shared.resume()
            }
        }, for: .profile)
    }

    /// No answer from the profile in `profileAnswerTimeout`: "Couldn't connect". The
    /// listener stays attached, and its answer, whenever it comes, puts Social right.
    private func armProfileTimeout(session s: Int) {
        profileTimeout?.cancel()
        profileTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.profileAnswerTimeout * 1_000_000_000)
            guard !Task.isCancelled, let self, self.session == s else { return }
            self.profileTimeout = nil
            if !self.profileLoaded { self.profileFailed = true }
        }
    }

    private func profileListenerFailed(uid: String, session s: Int) {
        listeners.remove(.profile)
        profileFailures += 1
        if !profileLoaded { profileFailed = true }
        profileRetry?.cancel()
        profileRetry = nil
        // Past a few tries, only "Try again" and coming back to the app try again.
        guard profileFailures <= Self.profileAutoRetries else { return }
        let delay = Self.profileRetryDelays[min(profileFailures - 1, Self.profileRetryDelays.count - 1)]
        profileRetry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard !Task.isCancelled, let self, self.session == s else { return }
            self.profileRetry = nil
            if self.profileLoaded {
                self.attachProfile(uid, session: s)
            } else {
                // A failure this early (a sign-in still reaching Firestore, say) most
                // likely ended the other listeners too: start them all again.
                self.restartListeners(keepFailed: true)
            }
        }
    }

    /// "Try again" on Social's "Couldn't connect", and back in front with it showing: every
    /// listener starts over now. Only before the profile has answered, so nothing that is
    /// on screen goes.
    func retryProfileConnection() {
        guard uid != nil, !profileLoaded else { return }
        restartListeners(keepFailed: false)
    }

    /// Back in front: "Couldn't connect" tries again now, and a profile listener that
    /// ended after its first answer (out of automatic tries) comes back.
    private func reattachProfileOnForeground() {
        guard let uid else { return }
        if !profileLoaded {
            if profileFailed { retryProfileConnection() }
        } else if !listeners.contains(.profile) {
            profileRetry?.cancel()
            profileRetry = nil
            attachProfile(uid, session: session)
        }
    }

    /// stop() then start() for the same account. `keepFailed` keeps "Couldn't connect" up
    /// through an automatic retry instead of flashing "Connecting…" each time.
    private func restartListeners(keepFailed: Bool) {
        guard let uid else { return }
        let failures = profileFailures
        stop()
        start(uid: uid)
        profileFailures = failures
        if keepFailed { profileFailed = true }
    }

    /// Sign-out: remove every listener and clear all state.
    func stop() {
        session &+= 1
        listeners.removeAll()
        profileTimeout?.cancel()
        profileTimeout = nil
        profileRetry?.cancel()
        profileRetry = nil
        profileFailures = 0
        profileFailed = false
        nightRetries.values.forEach { $0.cancel() }
        nightRetries = [:]
        nightFailures = [:]
        nights = [:]
        endedRetries.values.forEach { $0.cancel() }
        endedRetries = [:]
        endedFailures = [:]
        endedTokens = [:]
        endedNights = [:]
        mySharedNight = nil
        myEndedNights = []
        // Thread listeners belong to this account; the next one starts clean.
        ThreadStore.clearCache()
        friendUids = []
        incomingUids = []
        incomingDates = [:]
        outgoingUids = []
        blockedUids = []
        profiles = [:]
        resolving = []
        friendsListLoaded = false
        nightAnswered = []
        endedAnswered = []
        nightsKnown = false
        uid = nil
        askedPushForIncoming = false
        // The overrides belong to this account. Their calls' late finishes and
        // timeouts check `session` and drop themselves.
        pending = PendingFriendActions()
        // No night sync here: signed out, there is nothing to write or delete.
        applyMyProfile(nil, syncNight: false)
        profileLoaded = false
        appState?.postingIdentity = .unknown
        friends = []
        incoming = []
        incomingRequests = []
        outgoing = []
        blocked = []
        feed = []
    }

    private func applyMyProfile(_ profile: FriendProfile?, syncNight: Bool) {
        if myProfile != profile { myProfile = profile }
        rebuildMyNights()
        appState?.hasSocialProfile = (profile != nil)
        if syncNight { appState?.syncSharedNight() }
    }

    // MARK: - Profiles

    private func resolveProfiles(_ uids: Set<String>, session s: Int) {
        for id in uids where profiles[id] == nil && !resolving.contains(id) {
            resolving.insert(id)
            Task { [weak self, service] in
                // A profile that can't be read is answered like a missing one: nothing to show.
                let profile: FriendProfile?
                do {
                    profile = try await service.profile(uid: id)
                } catch {
                    profile = nil
                }
                guard let self, self.session == s else { return }
                self.resolving.remove(id)
                if let profile {
                    self.profiles[id] = profile
                    self.rebuild()
                } else {
                    // A profile that can't be read still counts as answered.
                    self.updateNightsKnown()
                }
            }
        }
    }

    /// When each of these requests was sent, by sender. A request without a readable
    /// `created_at` gets no entry.
    private static func requestDates(_ requests: [IncomingFriendRequest]) -> [String: Date] {
        var dates: [String: Date] = [:]
        for request in requests {
            if let sent = request.sentAt { dates[request.from] = sent }
        }
        return dates
    }

    private func rebuild() {
        func list(_ ids: [String]) -> [FriendProfile] {
            ids.compactMap { profiles[$0] }
                .sorted { $0.username.localizedCaseInsensitiveCompare($1.username) == .orderedAscending }
        }
        friends = list(friendUids)
        incoming = list(incomingUids)
        let requests = ActivityFeed.pendingRequests(profiles: incoming, dates: incomingDates)
        if requests != incomingRequests { incomingRequests = requests }
        outgoing = list(outgoingUids)
        blocked = list(blockedUids)
        if !incoming.isEmpty && !askedPushForIncoming {
            askedPushForIncoming = true
            let count = incoming.count
            Task { await PushRegistration.requestIfNeeded(incomingCount: count) }
        }
        feed = friends.flatMap { profile in
            FeedOrdering.merge(profile: profile, main: nights[profile.uid],
                               ended: endedNights[profile.uid] ?? [])
        }
        settlePending()
        updateNightsKnown()
    }

    /// Sets `nightsKnown` once every friend has been looked up and both of their night
    /// listeners have answered (a failure counts: it says there is nothing to show).
    private func updateNightsKnown() {
        guard !nightsKnown, friendsListLoaded else { return }
        let answered = friendUids.allSatisfy { fid in
            !resolving.contains(fid) && nightAnswered.contains(fid) && endedAnswered.contains(fid)
        }
        if answered { nightsKnown = true }
    }

    // MARK: - Friends' nights

    /// One listener per friend. A listener on a single doc is a `get`, which the rules allow;
    /// the collection cannot be queried.
    private func syncNightListeners(session s: Int) {
        let wanted = Set(friendUids)
        for case .night(let fid) in listeners.keys where !wanted.contains(fid) {
            listeners.remove(.night(fid))
        }
        for fid in Array(nightRetries.keys) where !wanted.contains(fid) {
            nightRetries[fid]?.cancel()
            nightRetries[fid] = nil
        }
        for fid in Array(nightFailures.keys) where !wanted.contains(fid) {
            nightFailures[fid] = nil
        }
        for fid in nights.keys where !wanted.contains(fid) {
            nights[fid] = nil
        }
        for fid in wanted where !listeners.contains(.night(fid)) && nightRetries[fid] == nil {
            attachNight(fid, session: s)
        }

        for case .ended(let fid) in listeners.keys where !wanted.contains(fid) {
            listeners.remove(.ended(fid))
            endedTokens[fid] = nil
        }
        for fid in Array(endedRetries.keys) where !wanted.contains(fid) {
            endedRetries[fid]?.cancel()
            endedRetries[fid] = nil
        }
        for fid in Array(endedFailures.keys) where !wanted.contains(fid) {
            endedFailures[fid] = nil
        }
        for fid in Array(endedNights.keys) where !wanted.contains(fid) {
            endedNights[fid] = nil
        }
        for fid in wanted where !listeners.contains(.ended(fid)) && endedRetries[fid] == nil {
            attachEnded(fid, session: s)
        }
    }

    /// Ended copies that can still be shown: ended and not yet expired.
    private static func unexpiredEnded(_ nights: [SharedNight], now: Date) -> [SharedNight] {
        nights.filter { $0.endedAt != nil && $0.expiresAt > now }
    }

    private func attachEnded(_ fid: String, session s: Int) {
        // A callback already queued by the listener this replaces must not touch the new one.
        let token = UUID()
        endedTokens[fid] = token
        let bound = Date().addingTimeInterval(Self.endedQueryMargin)
        listeners.set(service.watchEndedNights(owner: fid, expiringAfter: bound) { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self, self.session == s, self.endedTokens[fid] == token,
                      self.friendUids.contains(fid) else { return }
                self.endedAnswered.insert(fid)
                guard case .value(let ended) = update else {
                    // Keep what was shown (the feed still drops it on expiry): a denial
                    // here is usually a bound the server clock has passed, fixed by the
                    // quick re-attach. An unfriending removes the friend's nights anyway.
                    self.listeners.remove(.ended(fid))
                    self.retryEnded(fid, session: s)
                    self.updateNightsKnown()
                    return
                }
                self.endedFailures[fid] = nil
                self.endedNights[fid] = Self.unexpiredEnded(ended, now: Date())
                self.rebuild()
            }
        }, for: .ended(fid))
    }

    /// One retry per friend, with growing delays, like `retryNight`.
    private func retryEnded(_ fid: String, session s: Int) {
        guard endedRetries[fid] == nil else { return }
        let failures = (endedFailures[fid] ?? 0) + 1
        endedFailures[fid] = failures
        let delay = Self.endedRetryDelays[min(failures - 1, Self.endedRetryDelays.count - 1)]
        endedRetries[fid] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard !Task.isCancelled, let self, self.session == s else { return }
            self.endedRetries[fid] = nil
            guard self.friendUids.contains(fid), !self.listeners.contains(.ended(fid)) else { return }
            self.attachEnded(fid, session: s)
        }
    }

    private func attachNight(_ fid: String, session s: Int) {
        listeners.set(service.watchSharedNight(owner: fid) { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self, self.session == s, self.friendUids.contains(fid) else { return }
                self.nightAnswered.insert(fid)
                // Missing, unreadable (permission denied once expired or hidden) and
                // expired all mean the same thing: nothing to show. No banner.
                guard case .value(let night) = update else {
                    // An errored listener is dead. Try again later so a new night shows up.
                    self.nights[fid] = nil
                    self.listeners.remove(.night(fid))
                    self.retryNight(fid, session: s)
                    self.rebuild()
                    return
                }
                self.nightFailures[fid] = nil
                self.nights[fid] = night.flatMap { $0.expiresAt > Date() ? $0 : nil }
                self.rebuild()
            }
        }, for: .night(fid))
    }

    /// One retry per friend, with growing delays. A friend with no night has a live listener
    /// (the rules allow a missing doc); a denial only means expired-but-not-yet-deleted.
    private func retryNight(_ fid: String, session s: Int) {
        guard nightRetries[fid] == nil else { return }
        let failures = (nightFailures[fid] ?? 0) + 1
        nightFailures[fid] = failures
        let delay = Self.retryDelays[min(failures - 1, Self.retryDelays.count - 1)]
        nightRetries[fid] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard !Task.isCancelled, let self, self.session == s else { return }
            self.nightRetries[fid] = nil
            guard self.friendUids.contains(fid), !self.listeners.contains(.night(fid)) else { return }
            self.attachNight(fid, session: s)
        }
    }

    // MARK: - My own night

    /// The owner may always get their own `shared_nights` doc.
    private func attachMyNight(_ uid: String, session s: Int) {
        listeners.set(service.watchSharedNight(owner: uid) { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self, self.session == s else { return }
                let night: SharedNight?
                let failed: Bool
                switch update {
                case .value(let delivered): (night, failed) = (delivered, false)
                case .ended: (night, failed) = (nil, true)
                }
                self.mySharedNight = night.flatMap { $0.expiresAt > Date() ? $0 : nil }
                self.monitoring.step("mynight", "start=\(self.mySharedNight?.startedAtMs ?? 0) doc=\(night != nil) failed=\(failed)")
                if failed {
                    // Dead listener; the next foreground attaches it again.
                    self.listeners.remove(.myNight)
                }
                self.rebuildMyNights()
            }
        }, for: .myNight)
    }

    /// My ended copies. The owner may read all of them; the bound only skips expired
    /// copies TTL has not collected yet.
    private func attachMyEnded(_ uid: String, session s: Int) {
        let token = UUID()
        myEndedToken = token
        listeners.set(service.watchEndedNights(owner: uid, expiringAfter: Date()) { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self, self.session == s, self.myEndedToken == token else { return }
                guard case .value(let ended) = update else {
                    // Dead listener; the next foreground attaches it again.
                    self.listeners.remove(.myEnded)
                    return
                }
                self.myEndedNights = Self.unexpiredEnded(ended, now: Date())
                self.rebuildMyNights()
            }
        }, for: .myEnded)
    }

    private func rebuildMyNights() {
        guard let profile = myProfile else {
            if !myNights.isEmpty { myNights = [] }
            return
        }
        myNights = FeedOrdering.merge(profile: profile, main: mySharedNight, ended: myEndedNights)
        monitoring.step("mynights", myNights.map { "\($0.night.startedAtMs)" }.joined(separator: ","))
    }

    /// Back to the foreground: try every dead listener now instead of waiting out its back-off.
    /// Every ended-copy listener is attached again, live ones too: their `expires_at`
    /// bound was fixed at attach and the server clock may have passed it in the
    /// background. Their nights stay on screen until the new snapshot replaces them.
    private func reattachDeadNightListeners() {
        guard let uid else { return }
        let s = session
        if !listeners.contains(.myNight) { attachMyNight(uid, session: s) }
        attachMyEnded(uid, session: s)
        nightRetries.values.forEach { $0.cancel() }
        nightRetries = [:]
        for fid in friendUids where !listeners.contains(.night(fid)) {
            attachNight(fid, session: s)
        }
        endedRetries.values.forEach { $0.cancel() }
        endedRetries = [:]
        for fid in friendUids {
            attachEnded(fid, session: s)
        }
    }

    // MARK: - Actions (server callables)

    func claimUsername(_ name: String) async throws {
        try await service.claimUsername(name)
    }

    /// Saves my display name ("" clears it) and shows the saved name at once,
    /// without waiting for the profile listener, which then confirms it.
    /// Returns the name as saved, nil when cleared.
    @discardableResult
    func setDisplayName(_ name: String) async throws -> String? {
        let s = session
        let saved = try await service.setDisplayName(name)
        // Signed out or switched account while saving: that profile isn't shown any more.
        if session == s, var me = myProfile, me.name != saved {
            me.name = saved
            applyMyProfile(me, syncNight: false)
        }
        return saved
    }

    func search(_ q: String) async throws -> [FriendProfile] {
        try await social.searchUsers(query: q)
    }

    // MARK: - Friend requests (optimistic)

    /// Where I stand with `uid`, with any pending action on top. The base comes
    /// from the listeners' uid lists, not the profile lists, so a profile still
    /// loading doesn't read as "no relation" and flip a row back.
    func rowState(for uid: String) -> PendingFriendActions.RowState {
        pending.overlay(listenedState(for: uid), for: uid)
    }

    /// What the listeners alone say about `uid`.
    private func listenedState(for uid: String) -> PendingFriendActions.RowState {
        if friendUids.contains(uid) { return .friend }
        if incomingUids.contains(uid) { return .accept }
        if outgoingUids.contains(uid) { return .pending }
        return .add
    }

    /// Ends the overrides the listeners now show. Runs after every listener update.
    private func settlePending() {
        guard !pending.isEmpty else { return }
        var listened: [String: PendingFriendActions.RowState] = [:]
        for uid in pending.uids {
            listened[uid] = listenedState(for: uid)
        }
        pending.settle(listened)
    }

    /// Longest an override outlives its successful call when the listeners never
    /// show the change (offline, or a listener that died).
    private static let pendingTimeout: UInt64 = 10

    /// Shows `action` on `uid`'s row at once, then runs `call`, which returns
    /// what the server actually did. A failure puts the row back and rethrows,
    /// so the caller's alert says why. After a success the override stays until
    /// the listeners show the change (`settlePending`), or for at most 10 s.
    private func performOptimistic(
        _ action: PendingFriendActions.Action, for uid: String,
        _ call: () async throws -> PendingFriendActions.Action
    ) async throws {
        let s = session
        let ticket = pending.begin(action, for: uid)
        let done: PendingFriendActions.Action
        do {
            done = try await call()
        } catch {
            // After a sign-out `stop` has already cleared it.
            if session == s { pending.end(for: uid, ticket: ticket) }
            throw error
        }
        guard session == s else { return }
        let listened = listenedState(for: uid)
        guard pending.succeed(done, for: uid, ticket: ticket, listened: listened) else { return }
        let timeout = Self.pendingTimeout
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: timeout * 1_000_000_000)
            guard let self, self.session == s else { return }
            self.pending.end(for: uid, ticket: ticket)
        }
    }

    func sendRequest(to uid: String) async throws {
        try await performOptimistic(.requested, for: uid) {
            // They had already asked me, so the server made us friends.
            try await service.sendRequest(to: uid) == .becameFriends ? .accepted : .requested
        }
        // Only reached on success: the first request sent is the moment to ask.
        Task { await PushRegistration.requestIfNeeded(sentCount: 1) }
    }

    func respond(to uid: String, accept: Bool) async throws {
        try await performOptimistic(accept ? .accepted : .declined, for: uid) {
            try await service.respond(to: uid, accept: accept)
            return accept ? .accepted : .declined
        }
    }

    func cancelRequest(to uid: String) async throws {
        try await performOptimistic(.cancelled, for: uid) {
            try await service.cancelRequest(to: uid)
            return .cancelled
        }
    }

    func remove(_ uid: String) async throws {
        try await service.removeFriend(uid)
    }

    func block(_ uid: String) async throws {
        try await service.block(uid)
    }

    func unblock(_ uid: String) async throws {
        try await service.unblock(uid)
    }

    func report(_ uid: String, kind: ReportKind) async throws {
        try await service.report(uid, kind: kind)
    }

    /// Reports a comment by `authorUid` on the night `key`.
    func reportComment(_ commentId: String, by authorUid: String, on key: NightKey) async throws {
        try await service.reportComment(commentId, by: authorUid, on: key)
    }

    /// nil removes the photo.
    func setAvatar(_ image: UIImage?) async throws {
        var jpeg: Data?
        if let image {
            let size = CGSize(width: 256, height: 256)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                // Aspect-fill so a non-square photo is cropped, not squashed.
                let scale = max(size.width / image.size.width, size.height / image.size.height)
                let w = image.size.width * scale
                let h = image.size.height * scale
                image.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
            }
            guard let encoded = resized.jpegData(compressionQuality: 0.7) else {
                throw NSError(domain: "FriendsStore", code: 400,
                              userInfo: [NSLocalizedDescriptionKey: "That photo could not be used."])
            }
            jpeg = encoded
        }
        try await service.setAvatar(jpeg: jpeg)
    }
}

// MARK: - Optimistic friend actions

/// Friend actions just taken on this phone, by uid, shown on the rows before
/// the server and the Firestore listeners confirm them. Each `begin` gets a
/// ticket, so an older call that finishes late never ends a newer action's
/// override.
nonisolated struct PendingFriendActions {
    nonisolated enum Action: Equatable {
        case requested, accepted, declined, cancelled
    }

    /// What a person's row offers: Add, Pending (my request is out), Friends,
    /// or Accept (they asked me).
    nonisolated enum RowState: Equatable {
        case add, pending, friend, accept
    }

    private var entries: [String: (action: Action, ticket: Int)] = [:]
    private var lastTicket = 0

    var isEmpty: Bool { entries.isEmpty }
    var uids: [String] { Array(entries.keys) }

    func action(for uid: String) -> Action? { entries[uid]?.action }

    func isPending(_ uid: String) -> Bool { entries[uid] != nil }

    /// Shows `action` for `uid`, replacing any earlier one. The returned ticket
    /// names this action to `end(for:ticket:)` and `succeed`.
    @discardableResult
    mutating func begin(_ action: Action, for uid: String) -> Int {
        lastTicket += 1
        entries[uid] = (action: action, ticket: lastTicket)
        return lastTicket
    }

    mutating func end(for uid: String) {
        entries[uid] = nil
    }

    /// Ends `uid`'s override only while it is still the one `ticket` began: a
    /// failed call rolls its own row back, never a newer action's.
    mutating func end(for uid: String, ticket: Int) {
        if entries[uid]?.ticket == ticket { entries[uid] = nil }
    }

    /// The call for `ticket` succeeded and the server did `done` (a request to
    /// someone who had already asked me makes us friends). Ends the override
    /// when `listened`, the listeners' state, already shows it. True while it
    /// still waits for them; false once ended, or when a newer action or the
    /// listeners got there first.
    mutating func succeed(_ done: Action, for uid: String, ticket: Int, listened: RowState) -> Bool {
        guard entries[uid]?.ticket == ticket else { return false }
        if Self.isReflected(done, in: listened) {
            entries[uid] = nil
            return false
        }
        entries[uid] = (action: done, ticket: ticket)
        return true
    }

    /// Ends every override whose uid's state in `listened` (from the listeners
    /// alone) shows its action. Uids not in `listened` are left alone.
    mutating func settle(_ listened: [String: RowState]) {
        for (uid, state) in listened {
            if let action = entries[uid]?.action, Self.isReflected(action, in: state) {
                entries[uid] = nil
            }
        }
    }

    /// `state` with `uid`'s pending action on top.
    func overlay(_ state: RowState, for uid: String) -> RowState {
        guard let action = entries[uid]?.action else { return state }
        switch action {
        case .requested:
            switch state {
            case .add: return .pending
            // To someone who had asked me, a request makes us friends.
            case .accept: return .friend
            case .pending, .friend: return state
            }
        case .accepted:
            // Also while their request is gone and the friendship is not in yet:
            // the two come through different listeners, in either order.
            return .friend
        case .declined:
            return state == .accept ? .add : state
        case .cancelled:
            return state == .pending ? .add : state
        }
    }

    /// True once the listeners alone show what `action` did.
    static func isReflected(_ action: Action, in state: RowState) -> Bool {
        switch action {
        case .requested: return state == .pending || state == .friend
        case .accepted: return state == .friend
        case .declined: return state != .accept
        case .cancelled: return state != .pending
        }
    }
}
