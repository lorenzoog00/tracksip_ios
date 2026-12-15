//
//  NightThreadTests.swift
//  siptrackTests
//

import Testing
import Foundation
@testable import siptrack

// @MainActor: see CeilingCrossingTests.
@MainActor
struct NightThreadTests {

    // MARK: - Toggle math

    @Test func toggleMath() {
        let none: [Reaction: Int] = [:]
        let beer = ReactionMath.apply(counts: none, old: nil, new: .beer)
        #expect(beer == [.beer: 1])

        let water = ReactionMath.apply(counts: beer, old: .beer, new: .water)
        #expect(water == [.water: 1])

        let cleared = ReactionMath.apply(counts: water, old: .water, new: nil)
        #expect(cleared == [:])

        // Someone else's reactions stay put.
        let shared = ReactionMath.apply(counts: [.beer: 3, .water: 1], old: .beer, new: .water)
        #expect(shared == [.beer: 2, .water: 2])
    }

    @Test func toggleMathNeverNegative() {
        #expect(ReactionMath.apply(counts: [:], old: .beer, new: nil) == [:])
        #expect(ReactionMath.apply(counts: [.beer: 0], old: .beer, new: nil) == [:])
        #expect(ReactionMath.apply(counts: [.beer: -2], old: nil, new: .water) == [.water: 1])
    }

    // MARK: - Summary parse

    @Test func summaryParsesIntsAndDoubles() throws {
        let data: [String: Any] = [
            "reactions": ["beer": 3, "fire": Double(2), "laugh": Int64(1), "water": 0] as [String: Any],
            "reactors": ["a", "b"],
            "comment_count": Double(4),
            "latest_comments": [
                ["id": "c1", "uid": "a", "username": "ana", "text": "hi", "at": 1_700_000_000_000] as [String: Any],
                ["id": "c2", "uid": "b", "username": "beto", "text": "yo", "at": Double(1_700_000_060_000)] as [String: Any]
            ] as [[String: Any]]
        ]
        let summary = try #require(ThreadSummary.parse(data))
        // Keys from the old six-emoji set (fire, laugh) are ignored; zero counts too.
        #expect(summary.counts == [.beer: 3])
        #expect(summary.reactors == ["a", "b"])
        #expect(summary.commentCount == 4)
        #expect(summary.latest.map(\.id) == ["c1", "c2"])
        #expect(summary.latest.first?.username == "ana")
        #expect(summary.latest.first?.at == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(summary.latest.last?.isPending == false)
    }

    @Test func summaryIgnoresUnknownReactionKeys() throws {
        let data: [String: Any] = ["reactions": ["beer": 1, "skull": 5, "🍻": 2]]
        let summary = try #require(ThreadSummary.parse(data))
        #expect(summary.counts == [.beer: 1])
    }

    @Test func summaryMissingFieldsAreZero() throws {
        let summary = try #require(ThreadSummary.parse([:]))
        #expect(summary.counts.isEmpty)
        #expect(summary.reactors.isEmpty)
        #expect(summary.commentCount == 0)
        #expect(summary.latest.isEmpty)
        #expect(summary == ThreadSummary())
    }

    // MARK: - Night key

    @Test func nightKeyId() {
        let night = SharedNight(
            startedAt: Date(timeIntervalSince1970: 1_700_000_000.1234),
            endedAt: nil,
            lastDrinkAt: Date(timeIntervalSince1970: 1_700_000_000),
            expiresAt: Date(timeIntervalSince1970: 1_700_086_400),
            samples: [],
            drinks: []
        )
        let key = NightKey(owner: "abc", night: night)
        #expect(key.startedAt == 1_700_000_000_123)
        #expect(key.id == "abc_1700000000123")
    }

    // MARK: - Mentions

    private func query(_ marked: String) -> String? {
        // "|" marks the cursor.
        let cursor = marked.firstIndex(of: "|").map { marked.distance(from: marked.startIndex, to: $0) }
            ?? marked.count
        let text = marked.replacingOccurrences(of: "|", with: "")
        return MentionText.activeQuery(in: text, cursor: cursor)
    }

    @Test func activeQuery() {
        #expect(query("hey @bo|") == "bo")
        #expect(query("@") == "")
        #expect(query("hey @|") == "")
        #expect(query("a@b") == nil)
        #expect(query("hey @bo |") == nil)
        #expect(query("hey bo|") == nil)
        #expect(query("") == nil)
        // Cursor in the middle of a name: the part before the cursor.
        #expect(query("@bo|to") == "bo")
    }

    @Test func segmentsHighlightOnlyMentionedNames() {
        let mentions = [ThreadMention(uid: "u1", username: "beto")]
        let parts = MentionText.segments("hi @beto and @lu, see a@beto", mentions: mentions)
        #expect(parts.map { $0.0 } == ["hi ", "@beto", " and @lu, see a@beto"])
        #expect(parts.map { $0.1 } == [false, true, false])
    }

    @Test func segmentsTrailingPunctuationAndNoMentions() {
        let mentions = [ThreadMention(uid: "u1", username: "beto")]
        let parts = MentionText.segments("@beto.", mentions: mentions)
        #expect(parts.map { $0.0 } == ["@beto", "."])
        #expect(parts.map { $0.1 } == [true, false])

        let plain = MentionText.segments("hey @beto", mentions: [])
        #expect(plain.map { $0.0 } == ["hey @beto"])
        #expect(plain.map { $0.1 } == [false])
    }

    // MARK: - Drink chips

    @Test func drinkChips() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        func drink(_ name: String, _ minutes: Double) -> SharedDrink {
            SharedDrink(name: name, icon: name.lowercased(), at: start.addingTimeInterval(minutes * 60))
        }
        let drinks = [drink("Beer", 0), drink("Beer", 10), drink("Tequila", 20),
                      drink("Beer", 30), drink("Wine", 40)]
        let chips = DrinkSummary.chips(drinks)
        #expect(chips.map { $0.name } == ["Beer", "Tequila", "Wine"])
        #expect(chips.map { $0.count } == [3, 1, 1])
        #expect(chips.map { $0.icon } == ["beer", "tequila", "wine"])
        #expect(DrinkSummary.chips([]).isEmpty)
    }

    // MARK: - Reaction bar fit

    @Test func reactionBarShowsWhatWasUsed() {
        // Read-only bars show only reactions someone used, in allCases order.
        let layout = ReactionBarLayout.visible(counts: [.water: 1, .beer: 2], mine: .water)
        #expect(layout.shown == [.beer, .water])
        #expect(layout.hidden == 0)
        #expect(ReactionBarLayout.visible(counts: [:], mine: nil).shown.isEmpty)
        #expect(Reaction.allCases == [.beer, .water])
    }

    // MARK: - Comment sheet

    @Test func mentionSuggestionsOrderDedupeAndFilter() {
        func names(_ query: String, limit: Int = MentionSuggestions.defaultLimit) -> [String] {
            MentionSuggestions.candidates(
                query: query, owner: "ana", reacted: ["beto", "Lu"],
                commenters: ["beto", "carla", "me"], friends: ["Ana", "bruno", "zed"],
                me: "me", limit: limit
            ).map(\.username)
        }
        // Owner, reactors, commenters, friends; each once; never me; capped.
        #expect(names("") == ["ana", "beto", "Lu", "carla", "bruno"])
        #expect(names("", limit: 2) == ["ana", "beto"])
        // Prefix, case-insensitive.
        #expect(names("B") == ["beto", "bruno"])
        #expect(names("l") == ["Lu"])
        #expect(names("me").isEmpty)
        #expect(names("x").isEmpty)

        let sources = MentionSuggestions.candidates(
            query: "", owner: "ana", reacted: ["beto"], commenters: ["carla"], friends: ["ANA", "zed"], me: "me"
        ).map(\.source)
        #expect(sources == [.owner, .reacted, .commented, .friend])
    }

    @Test func mentionCompletionReplacesThePartialName() {
        let end = MentionSuggestions.complete("hey @bo", cursor: 7, with: "beto")
        #expect(end?.text == "hey @beto ")
        #expect(end?.cursor == 10)

        // Cursor inside a name: the whole name is replaced, the space reused.
        let middle = MentionSuggestions.complete("@boto rest", cursor: 3, with: "beto")
        #expect(middle?.text == "@beto rest")
        #expect(middle?.cursor == 6)

        let bare = MentionSuggestions.complete("@", cursor: 1, with: "lu")
        #expect(bare?.text == "@lu ")
        #expect(bare?.cursor == 4)

        #expect(MentionSuggestions.complete("hi", cursor: 2, with: "lu") == nil)
        #expect(MentionSuggestions.complete("a@b", cursor: 3, with: "lu") == nil)
    }

    @Test func pickedNamesStayPillsOnlyWhileWritten() {
        #expect(MentionSuggestions.stillMentioned(["beto", "lu"], in: "hey @Beto and lu") == ["beto"])
        #expect(MentionSuggestions.stillMentioned(["beto"], in: "hey @bet").isEmpty)
        #expect(MentionSuggestions.stillMentioned([], in: "@beto").isEmpty)
    }

    @Test func commentDraftCountsLikeTheServer() {
        #expect(CommentDraft.length("  hi \n") == 2)
        #expect(!CommentDraft.canSend("   \n"))
        #expect(CommentDraft.canSend(String(repeating: "a", count: 200)))
        #expect(!CommentDraft.canSend(String(repeating: "a", count: 201)))
        // JS Array.from counts Unicode scalars: a flag is two.
        #expect(CommentDraft.length("🇦🇷") == 2)
        #expect(CommentDraft.canSend(String(repeating: "🇦🇷", count: 100)))
        #expect(!CommentDraft.canSend(String(repeating: "🇦🇷", count: 101)))
    }

    @Test func myPendingCommentKeepsItsRowWhenConfirmed() {
        let other = ThreadComment(id: "c1", uid: "u2", username: "beto", text: "hi",
                                  mentions: [], at: Date())
        let pending = ThreadComment(id: "pending-1", uid: "me", username: "ana", text: "hi",
                                    mentions: [], at: Date(), isPending: true)
        var confirmed = pending
        confirmed.id = "srv-1"
        confirmed.isPending = false

        let before = CommentRowKeys.keys([other, pending], myUid: "me")
        let after = CommentRowKeys.keys([other, confirmed], myUid: "me")
        #expect(before == after)
        #expect(before[0] == "c1")

        // Two of mine with the same text stay distinct.
        let twice = CommentRowKeys.keys([confirmed, pending], myUid: "me")
        #expect(Set(twice).count == 2)
    }

    // MARK: - No user, unavailable night

    @Test func noUserGivesAnInertUncachedStore() async {
        let key = NightKey(owner: "abc", startedAt: 1_700_000_000_000)
        let store = NightThreadStore.store(for: key, myUid: "")
        #expect(!store.hasUser)
        #expect(NightThreadStore.cache[key] == nil)
        // Nothing reaches Firestore or a callable: these all return at once.
        store.hold()
        await store.refresh()
        let sent = await store.send("hi")
        #expect(sent == false)
        #expect(store.comments.isEmpty)
        #expect(!store.isUnavailable)
    }

    @Test func onlyNotFoundAndPermissionDeniedMeanTheNightIsGone() {
        func error(_ status: String?, code: Int = 404) -> NSError {
            var info: [String: Any] = [NSLocalizedDescriptionKey: "x"]
            if let status { info[FirebaseManager.callableStatusKey] = status }
            return NSError(domain: "FirebaseManager", code: code, userInfo: info)
        }
        #expect(FirebaseManager.isNightUnavailable(error("NOT_FOUND")))
        #expect(FirebaseManager.isNightUnavailable(error("PERMISSION_DENIED", code: 403)))
        #expect(!FirebaseManager.isNightUnavailable(error("INTERNAL", code: 500)))
        // A function that isn't deployed is a 404 with no callable status.
        #expect(!FirebaseManager.isNightUnavailable(error(nil)))
        #expect(!FirebaseManager.isNightUnavailable(URLError(.notConnectedToInternet)))
    }

    // MARK: - Before the thread has loaded

    @Test func knownCommentsShowWhileTheThreadLoads() {
        func c(_ id: String) -> ThreadComment {
            ThreadComment(id: id, uid: "a", username: "a", text: id, mentions: [],
                          at: Date(timeIntervalSince1970: 0), isPending: false)
        }
        // The one the summary brought, before (or without) the thread itself.
        #expect(ThreadLoad.loading.comments(thread: [], latest: [c("1")]).map(\.id) == ["1"])
        #expect(ThreadLoad.failed.comments(thread: [], latest: [c("1")]).map(\.id) == ["1"])
        // Mine on its way goes last, and nothing shows twice.
        #expect(ThreadLoad.loading.comments(thread: [c("mine")], latest: [c("1")]).map(\.id) == ["1", "mine"])
        #expect(ThreadLoad.loading.comments(thread: [c("1")], latest: [c("1")]).map(\.id) == ["1"])
        // Loaded, the thread is all there is: a deleted comment doesn't come back.
        #expect(ThreadLoad.loaded.comments(thread: [], latest: [c("1")]).isEmpty)
    }

    // MARK: - Card comment count

    @Test func cardCommentCountLeavesOutBlockedPeopleOrShowsNone() {
        func c(_ id: String, _ uid: String) -> ThreadComment {
            ThreadComment(id: id, uid: uid, username: uid, text: "hi", mentions: [],
                          at: Date(timeIntervalSince1970: 0), isPending: false)
        }
        var summary = ThreadSummary()
        summary.commentCount = 2
        summary.latest = [c("1", "a"), c("2", "b")]
        // Nobody blocked: the server's count.
        #expect(summary.visibleCommentCount(blocked: []) == 2)
        // Every comment is in the summary: count the visible ones.
        #expect(summary.visibleCommentCount(blocked: ["b"]) == 1)
        // More comments than the summary carries: can't tell, so no number.
        summary.commentCount = 7
        #expect(summary.visibleCommentCount(blocked: ["b"]) == nil)
        #expect(summary.visibleCommentCount(blocked: []) == 7)
    }

    // MARK: - A photo opened from the bell

    private let bellStart = Date(timeIntervalSince1970: 1_800_000_000)

    /// `uid`'s night, not over yet: started at `bellStart` unless `start` says otherwise.
    private func bellNight(_ uid: String, _ username: String, start: Date? = nil) -> FeedItem {
        let started = start ?? bellStart
        let night = SharedNight(
            startedAt: started, endedAt: nil, lastDrinkAt: started,
            expiresAt: started.addingTimeInterval(SharedNight.lifetime), samples: [0], drinks: []
        )
        return FeedItem(profile: FriendProfile(uid: uid, username: username, photoURL: nil, avatarColor: "#fff"),
                        night: night)
    }

    /// Photo `id` as its doc reads, posted to `owner`'s night of `bellStart`.
    private func bellPost(_ id: String, owner: String, drinkNumber: Int = 1) -> PhotoPost {
        PhotoPost(
            id: id, owner: owner, startedAt: SharedNight.ms(bellStart),
            takenAt: bellStart.addingTimeInterval(600),
            mainURL: URL(string: "https://example.com/\(id).jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: drinkNumber, bac: nil
        )
    }

    /// A photo row or push: the row's id is its comment's (`c_{commentId}`).
    private func bellTarget(owner: String, photo: String, name: String = "",
                            comment: String? = nil) -> ActivityPhotoTarget {
        ActivityPhotoTarget(key: NightKey(owner: owner, startedAt: SharedNight.ms(bellStart), photoId: photo),
                            ownerName: name, commentId: comment, itemId: comment.map { "c_\($0)" })
    }

    @Test func activityPhotoComesFromTheFeedOrItsNight() throws {
        let ana = bellNight("A", "ana")
        let me = bellNight("me", "sam")
        let target = bellTarget(owner: "A", photo: "p1", name: "ana", comment: "c1")
        let read = bellPost("p1", owner: "A")

        // The feed's own item wins over the post read from its doc.
        let loaded = PhotoFeedItem(profile: ana.profile, night: ana.night,
                                   post: bellPost("p1", owner: "A", drinkNumber: 3), isMine: false)
        let fromFeed = try #require(ActivityPhotoResolve.item(target: target, feedItems: [loaded],
                                                              nights: [ana], post: read, myUid: "me"))
        #expect(fromFeed == loaded)

        // Not in the feed (another photo is): the post read, on its night as listed.
        let other = PhotoFeedItem(profile: ana.profile, night: ana.night,
                                  post: bellPost("p2", owner: "A"), isMine: false)
        let fromDoc = try #require(ActivityPhotoResolve.item(target: target, feedItems: [other],
                                                             nights: [me, ana], post: read, myUid: "me"))
        #expect(fromDoc == PhotoFeedItem(profile: ana.profile, night: ana.night, post: read, isMine: false))

        // On my own night, it's mine.
        let mine = try #require(ActivityPhotoResolve.item(
            target: bellTarget(owner: "me", photo: "p3"), feedItems: [],
            nights: [ana, me], post: bellPost("p3", owner: "me"), myUid: "me"))
        #expect(mine.isMine)
        #expect(mine.profile.username == "sam")
        #expect(mine.night == me.night)

        // Its night isn't listed (over, or no longer a friend's; another night of theirs
        // doesn't count): gone.
        let anaLater = bellNight("A", "ana", start: bellStart.addingTimeInterval(3_600))
        #expect(ActivityPhotoResolve.item(target: target, feedItems: [], nights: [me, anaLater],
                                          post: read, myUid: "me") == nil)
        // Nothing read (gone, or not ours to read), or another photo's post: gone.
        #expect(ActivityPhotoResolve.item(target: target, feedItems: [], nights: [ana],
                                          post: nil, myUid: "me") == nil)
        #expect(ActivityPhotoResolve.item(target: target, feedItems: [], nights: [ana],
                                          post: bellPost("p2", owner: "A"), myUid: "me") == nil)

        // Marked and not marked, the same photo's sheet is two different items.
        #expect(target.id == "A_1800000000000_p1c1")
        #expect(bellTarget(owner: "A", photo: "p1").id == "A_1800000000000_p1")
    }

    @Test func highlightTargetsOnlyAShownComment() {
        let shown = ["c1", "c2", "c3"]
        #expect(ActivityPhotoResolve.highlight(commentIds: shown, wanted: "c2") == "c2")
        // Deleted, or written by someone blocked: nothing is marked and the sheet opens as usual.
        #expect(ActivityPhotoResolve.highlight(commentIds: shown, wanted: "c9") == nil)
        #expect(ActivityPhotoResolve.highlight(commentIds: [], wanted: "c1") == nil)
        // A reaction row has no comment to mark.
        #expect(ActivityPhotoResolve.highlight(commentIds: shown, wanted: nil) == nil)
        #expect(ActivityPhotoResolve.highlight(commentIds: shown + [""], wanted: "") == nil)
    }

    @Test func activityPhotoTitles() {
        let ana = bellNight("A", "ana")
        let me = bellNight("me", "sam")
        func title(owner: String, name: String, nights: [FeedItem]) -> String {
            ActivityPhotoResolve.title(target: bellTarget(owner: owner, photo: "p1", name: name),
                                       nights: nights, myUid: "me")
        }
        // From a row: the name it carries.
        #expect(title(owner: "A", name: "ana", nights: []) == "@ana's photo")
        // From a push, which names nobody: the name its night gives.
        #expect(title(owner: "A", name: "", nights: [me, ana]) == "@ana's photo")
        #expect(ActivityPhotoResolve.ownerName(target: bellTarget(owner: "A", photo: "p1"), nights: [ana]) == "ana")
        // Mine, named or not.
        #expect(title(owner: "me", name: "", nights: []) == "Your photo")
        #expect(title(owner: "me", name: "sam", nights: [me]) == "Your photo")
        // No name, and its night isn't listed: still a title.
        #expect(title(owner: "A", name: "", nights: [me]) == "Photo")
        #expect(ActivityPhotoResolve.ownerName(target: bellTarget(owner: "A", photo: "p1"), nights: [me]) == "")
    }
}
