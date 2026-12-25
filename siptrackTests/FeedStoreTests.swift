import Foundation
import Testing
@testable import siptrack

/// A `PhotoService` whose night listeners the test drives: `deliver` and `end` answer the
/// listener of one night, as Firestore would.
@MainActor
final class FakePhotoService: PhotoService {
    /// The open listeners, by night key (`{owner}_{startedAt}`).
    private(set) var watchers: [String: (ListenerUpdate<[PhotoPost]>) -> Void] = [:]
    /// Every listener started, by night key, in order.
    private(set) var started: [String] = []

    func post(_ payload: PostPayload) async throws -> PhotoPost? {
        throw CancellationError()
    }

    func delete(startedAt: Int64, photoId: String) async throws {
        throw CancellationError()
    }

    func stored(startedAt: Int64, photoId: String) async throws -> PhotoPost? {
        nil
    }

    /// What reading one photo's doc answers.
    var photoAnswer: Result<PhotoPost?, Error> = .success(nil)

    func photo(owner: String, startedAt: Int64, photoId: String) async throws -> PhotoPost? {
        try photoAnswer.get()
    }

    func watchPhotos(owner: String, startedAt: Int64, limit: Int,
                     _ update: @escaping (ListenerUpdate<[PhotoPost]>) -> Void) -> ListenerWatch {
        let key = "\(owner)_\(startedAt)"
        watchers[key] = update
        started.append(key)
        return ListenerWatch { [weak self] in self?.watchers[key] = nil }
    }

    func deliver(_ posts: [PhotoPost], to item: FeedItem) {
        watchers[item.id]?(.value(posts))
    }

    func end(_ item: FeedItem) {
        watchers[item.id]?(.ended)
    }
}

/// The feed's store over a fake backend and a real posting queue (`PostHarness`): what it
/// shows as my posts go from "Posting…" to posted, and which nights it listens to.
@MainActor
struct FeedStoreTests {
    private let service = FakePhotoService()

    private func night(start: Date) -> SharedNight {
        // Expiry against the real clock: the store only listens to unexpired nights.
        SharedNight(startedAt: SharedNight.wholeSecond(start), endedAt: nil, lastDrinkAt: start,
                    expiresAt: Date().addingTimeInterval(3600), samples: [0], drinks: [])
    }

    private func item(_ uid: String, start: Date) -> FeedItem {
        FeedItem(profile: FriendProfile(uid: uid, username: uid, photoURL: nil, avatarColor: "#fff"),
                 night: night(start: start))
    }

    /// The harness's night, as FriendsStore lists it as mine.
    private func myNight(_ harness: PostHarness) -> FeedItem {
        item("me", start: harness.event.startTime)
    }

    private func photo(_ id: String, on item: FeedItem) -> PhotoPost {
        PhotoPost(
            id: id, owner: item.profile.uid, startedAt: item.night.startedAtMs,
            takenAt: item.night.startedAt.addingTimeInterval(60),
            mainURL: URL(string: "https://example.com/\(id).jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: 1, bac: nil
        )
    }

    /// A store following `harness`'s queue, showing my night (and `friends`').
    private func makeFeed(_ harness: PostHarness, friends: [FeedItem] = []) -> FeedStore {
        let feed = FeedStore(service: service, posting: harness.center)
        feed.followPosting()
        feed.show(uid: "me", nights: friends, mine: [myNight(harness)], blocked: [], nightsKnown: true)
        return feed
    }

    /// Every row id the feed draws: a photo on two rows is the bug that once left a post
    /// stuck on "Posting…" (the list kept the pending row and dropped the posted one).
    private func rowIds(_ feed: FeedStore) -> [String] {
        feed.items.map(\.id) + feed.myPending.map(\.photoId)
    }

    private func eachRowOnce(_ feed: FeedStore) -> Bool {
        let ids = rowIds(feed)
        return Set(ids).count == ids.count
    }

    // MARK: - Posting end to end

    @Test func aPhotoReadFromTheBellIsFoundOrGoneButNeverGoneOnAFailedRead() async {
        let feed = FeedStore(service: service, posting: nil)
        let ana = item("ana", start: Date().addingTimeInterval(-600))
        let post = photo("p1", on: ana)
        let key = NightKey(owner: "ana", startedAt: ana.night.startedAtMs, photoId: "p1")
        #expect(await feed.readPhoto(NightKey(owner: "ana", startedAt: 1)) == .gone)
        #expect(await feed.readPhoto(key) == .gone)
        service.photoAnswer = .failure(PhotoServiceError.notVisible)
        #expect(await feed.readPhoto(key) == .gone)
        service.photoAnswer = .success(post)
        #expect(await feed.readPhoto(key) == .found(post))

        // Offline: still trying, with nothing said about the photo, until cancelled.
        service.photoAnswer = .failure(URLError(.notConnectedToInternet))
        let reading = Task { await feed.readPhoto(key) }
        reading.cancel()
        #expect(await reading.value == nil)
    }

    @Test func aPostGoesFromPostingToPostedOnTheFeedAndStaysOneRow() async throws {
        let harness = PostHarness()
        let feed = makeFeed(harness)
        let mine = myNight(harness)
        #expect(service.watchers[mine.id] != nil)

        harness.uploader.holdPosts = true
        try #require(harness.post() != nil)
        await harness.waitForPostCalls(1)
        let sent = try #require(harness.uploader.posted.first)
        // On its way: a "Posting…" card, no posted one.
        #expect(feed.myPending.map(\.photoId) == [sent.photoId])
        #expect(feed.items.isEmpty)
        #expect(eachRowOnce(feed))

        // The server answers: posted at once, from its answer, before the listener has it.
        harness.uploader.releasePosts()
        await harness.center.waitUntilIdle()
        #expect(feed.items.map(\.id) == [sent.photoId])
        #expect(feed.items.first?.isMine == true)
        #expect(feed.myPending.isEmpty)
        #expect(eachRowOnce(feed))

        // My night's listener brings it: its copy takes over, still one row.
        service.deliver([PhotoPost(
            id: sent.photoId, owner: "me", startedAt: sent.startedAt, takenAt: sent.takenAt,
            mainURL: URL(string: "https://storage.example.com/listener.jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: 1, bac: nil
        )], to: mine)
        #expect(await settle(until: { harness.center.confirmed.isEmpty }))
        #expect(feed.items.map(\.id) == [sent.photoId])
        #expect(feed.items.first?.post.mainURL.absoluteString == "https://storage.example.com/listener.jpg")
        #expect(feed.myPending.isEmpty)
        #expect(harness.center.awaitingFeed.isEmpty)
        #expect(eachRowOnce(feed))
    }

    @Test func aPostTheListenerBringsWhileItsCallIsOutIsOnOneRow() async throws {
        let harness = PostHarness()
        let feed = makeFeed(harness)
        let mine = myNight(harness)
        harness.uploader.holdPosts = true
        try #require(harness.post() != nil)
        await harness.waitForPostCalls(1)
        let sent = try #require(harness.uploader.posted.first)

        service.deliver([PhotoPost(
            id: sent.photoId, owner: "me", startedAt: sent.startedAt, takenAt: sent.takenAt,
            mainURL: URL(string: "https://storage.example.com/early.jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: 1, bac: nil
        )], to: mine)
        #expect(await settle(until: { feed.items.count == 1 }))
        #expect(feed.items.map(\.id) == [sent.photoId])
        #expect(feed.myPending.isEmpty)
        #expect(eachRowOnce(feed))

        // The call coming back late changes nothing.
        harness.uploader.releasePosts()
        await harness.center.waitUntilIdle()
        #expect(feed.items.map(\.id) == [sent.photoId])
        #expect(feed.myPending.isEmpty)
        #expect(eachRowOnce(feed))
    }

    @Test func aPostWhoseAnswerIsUnreadSaysPostedUntilTheListenerBringsIt() async throws {
        let harness = PostHarness()
        let feed = makeFeed(harness)
        let mine = myNight(harness)
        harness.uploader.answersUnreadably = true
        try #require(harness.post() != nil)
        await harness.center.waitUntilIdle()
        let sent = try #require(harness.uploader.posted.first)
        // Its card stays, as "Posted": never back to "Posting…", never gone.
        #expect(feed.myPending.map(\.photoId) == [sent.photoId])
        #expect(feed.myPostedAwaiting == [sent.photoId])
        #expect(feed.items.isEmpty)

        service.deliver([PhotoPost(
            id: sent.photoId, owner: "me", startedAt: sent.startedAt, takenAt: sent.takenAt,
            mainURL: URL(string: "https://storage.example.com/late.jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: 1, bac: nil
        )], to: mine)
        #expect(await settle(until: { feed.items.count == 1 }))
        #expect(feed.myPending.isEmpty)
        #expect(feed.myPostedAwaiting.isEmpty)
        #expect(eachRowOnce(feed))
    }

    @Test func signedOutTheFeedShowsNoPostOfMine() async throws {
        let harness = PostHarness()
        let feed = FeedStore(service: service, posting: harness.center)
        feed.followPosting()
        feed.show(uid: nil, nights: [], mine: [myNight(harness)], blocked: [], nightsKnown: true)
        harness.uploader.holdPosts = true
        try #require(harness.post() != nil)
        await harness.waitForPostCalls(1)
        #expect(feed.myPending.isEmpty)
        #expect(feed.items.isEmpty)
        #expect(service.watchers.isEmpty)
        harness.uploader.releasePosts()
        await harness.center.waitUntilIdle()
    }

    // MARK: - Nights listened to

    @Test func eachNightHasItsOwnListenerAndOneThatLeavesStops() async throws {
        let harness = PostHarness()
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let ana = item("ana", start: base)
        let ben = item("ben", start: base.addingTimeInterval(600))
        let feed = makeFeed(harness, friends: [ana, ben])
        #expect(Set(service.watchers.keys) == [ana.id, ben.id, myNight(harness).id])

        service.deliver([photo("a1", on: ana)], to: ana)
        service.deliver([photo("b1", on: ben)], to: ben)
        #expect(await settle(until: { feed.items.count == 2 }))
        #expect(Set(feed.items.map(\.id)) == ["a1", "b1"])

        // Ben's night leaves FriendsStore: its listener stops and its photo goes.
        feed.show(uid: "me", nights: [ana], mine: [myNight(harness)], blocked: [], nightsKnown: true)
        #expect(service.watchers[ben.id] == nil)
        #expect(service.watchers[ana.id] != nil)
        #expect(feed.items.map(\.id) == ["a1"])
        // Ana's listener stayed as it was: never started twice.
        #expect(service.started.filter { $0 == ana.id }.count == 1)
    }

    @Test func aBlockedFriendsNightIsNeverListenedTo() {
        let harness = PostHarness()
        let ana = item("ana", start: Date(timeIntervalSince1970: 1_800_000_000))
        let feed = FeedStore(service: service, posting: harness.center)
        feed.show(uid: "me", nights: [ana], mine: [], blocked: ["ana"], nightsKnown: true)
        #expect(service.watchers[ana.id] == nil)
    }

    @Test func noPhotosFromFriendsIsSaidOnlyOnceEveryFriendNightAnswered() async {
        let harness = PostHarness()
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let ana = item("ana", start: base)
        let ben = item("ben", start: base.addingTimeInterval(600))
        let feed = makeFeed(harness, friends: [ana, ben])
        #expect(!feed.friendPhotosLoaded)

        service.deliver([], to: ana)
        #expect(await settle(until: { feed.friendPhotosLoaded }) == false)
        // A night that can't be read has answered too: it shows nothing.
        service.end(ben)
        #expect(await settle(until: { feed.friendPhotosLoaded }))
        #expect(feed.items.isEmpty)
    }

    // MARK: - Pull to refresh

    @Test func aRefreshWithEveryNightListeningStillSpinsLongEnoughToBeSeen() async {
        let clock = ManualClock()
        let feed = FeedStore(service: service, posting: nil, clock: clock)
        feed.show(uid: "me", nights: [item("ana", start: Date())], mine: [], blocked: [], nightsKnown: true)
        var done = false
        let refreshing = Task {
            await feed.refresh()
            done = true
        }
        #expect(await settle(until: { clock.sleeping == 1 }))
        clock.advance(by: .milliseconds(500))
        #expect(await settle(until: { done }) == false)
        clock.advance(by: .milliseconds(100))
        #expect(await settle(until: { done }))
        await refreshing.value
    }

    @Test func aRefreshWaitsForTheNightsItListensToAgainButNotForever() async {
        let clock = ManualClock()
        let feed = FeedStore(service: service, posting: nil, clock: clock)
        let ana = item("ana", start: Date())
        feed.show(uid: "me", nights: [ana], mine: [], blocked: [], nightsKnown: true)
        service.end(ana)
        #expect(await settle(until: { service.watchers[ana.id] == nil }))

        // Its listener starts again, and the spinner stays until it answers.
        var done = false
        let answered = Task {
            await feed.refresh()
            done = true
        }
        #expect(await settle(until: { clock.sleeping == 1 }))
        #expect(service.started == [ana.id, ana.id])
        clock.advance(by: .milliseconds(600))
        #expect(await settle(until: { clock.sleeping == 1 }))
        #expect(!done)
        service.deliver([photo("a1", on: ana)], to: ana)
        #expect(await settle(until: { feed.items.count == 1 }))
        clock.advance(by: .milliseconds(100))
        #expect(await settle(until: { done }))
        await answered.value

        // One that never answers holds it for 2 s in all.
        service.end(ana)
        #expect(await settle(until: { service.watchers[ana.id] == nil }))
        done = false
        let unanswered = Task {
            await feed.refresh()
            done = true
        }
        #expect(await settle(until: { clock.sleeping == 1 }))
        clock.advance(by: .milliseconds(600))
        for _ in 0..<14 {
            #expect(await settle(until: { clock.sleeping == 1 }))
            #expect(!done)
            clock.advance(by: .milliseconds(100))
        }
        #expect(await settle(until: { done }))
        await unanswered.value
    }

    @Test func aReportedPhotoStaysHiddenForThatAccount() async {
        let harness = PostHarness()
        let uid = "hide-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "hiddenPhotoPosts.\(uid)") }
        let ana = item("ana", start: Date(timeIntervalSince1970: 1_800_000_000))
        let feed = FeedStore(service: service, posting: harness.center)
        feed.show(uid: uid, nights: [ana], mine: [], blocked: [], nightsKnown: true)
        service.deliver([photo("a1", on: ana), photo("a2", on: ana)], to: ana)
        #expect(await settle(until: { feed.items.count == 2 }))

        feed.hide("a1")
        #expect(feed.items.map(\.id) == ["a2"])
        #expect(feed.isHidden("a1"))

        // A new store for the same account, as after a relaunch: still hidden.
        let again = FeedStore(service: FakePhotoService(), posting: harness.center)
        again.show(uid: uid, nights: [ana], mine: [], blocked: [], nightsKnown: true)
        #expect(again.isHidden("a1"))
    }
}
