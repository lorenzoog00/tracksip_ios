//
//  SocialFeedLogicTests.swift
//  siptrackTests
//

import Foundation
import Testing
@testable import siptrack

/// The decisions the rebuilt Social views take from plain values.
@MainActor
struct SocialFeedLogicTests {
    // MARK: - What sits under the posts

    @Test func footerNeverFlashesBeforeItsDataAnswers() {
        // No friends, once friends are known.
        #expect(SocialFeedFooter.pick(nightsKnown: true, hasFriends: false, hasFriendPosts: false,
                                      friendPhotosLoaded: true) == .noFriends)
        // Friends not known yet: never "no friends", the placeholders instead.
        #expect(SocialFeedFooter.pick(nightsKnown: false, hasFriends: false, hasFriendPosts: false,
                                      friendPhotosLoaded: false) == .loading)
        // Friends, their photos still on the way.
        #expect(SocialFeedFooter.pick(nightsKnown: true, hasFriends: true, hasFriendPosts: false,
                                      friendPhotosLoaded: false) == .loading)
        // Friends, their photos answered, none there.
        #expect(SocialFeedFooter.pick(nightsKnown: true, hasFriends: true, hasFriendPosts: false,
                                      friendPhotosLoaded: true) == .noFriendPhotos)
        // A friend's photo is there: nothing under the posts.
        #expect(SocialFeedFooter.pick(nightsKnown: true, hasFriends: true, hasFriendPosts: true,
                                      friendPhotosLoaded: false) == .none)
        #expect(SocialFeedFooter.pick(nightsKnown: true, hasFriends: true, hasFriendPosts: true,
                                      friendPhotosLoaded: true) == .none)
    }

    @Test func requestsRowCountsItsRequests() {
        #expect(FriendRequestsCopy.title(count: 1) == "1 friend request")
        #expect(FriendRequestsCopy.title(count: 3) == "3 friend requests")
    }

    // MARK: - The comment sheet's words

    @Test func emptyThreadSaysWhoToTalkTo() {
        #expect(NightThreadCopy.empty(isOwn: true, ownerName: "ana") == "Your friends' comments show up here.")
        #expect(NightThreadCopy.empty(isOwn: false, ownerName: "ana") == "Say something to @ana.")
        // A push opened it before the owner's name loaded.
        #expect(NightThreadCopy.empty(isOwn: false, ownerName: "") == "Say something.")
    }

    @Test func reactedLineListsNamesThenMe() {
        #expect(NightThreadCopy.reacted([], includingMe: false) == "No reactions yet")
        #expect(NightThreadCopy.reacted([], includingMe: true) == "Reacted: you")
        #expect(NightThreadCopy.reacted(["beto", "lu"], includingMe: true) == "Reacted: @beto, @lu, you")
        #expect(NightThreadCopy.reacted(["beto"], includingMe: false) == "Reacted: @beto")
    }

    @Test func suggestionSaysWhyTheNameIsThere() {
        #expect(MentionCandidate.Source.owner.label == "Owner")
        #expect(MentionCandidate.Source.reacted.label == "Reacted")
        #expect(MentionCandidate.Source.commented.label == "Commented")
        #expect(MentionCandidate.Source.friend.label == "Friend")
    }

    @Test func commentWordsKeepTheTextAndAddTheName() {
        let comment = ThreadComment(id: "c", uid: "b", username: "beto", text: "hi @ana and @nobody",
                                    mentions: [ThreadMention(uid: "a", username: "ana")], at: Date())
        let plain = CommentWords.attributed(comment, withName: false)
        #expect(String(plain.characters) == "hi @ana and @nobody")
        let named = CommentWords.attributed(comment, withName: true)
        #expect(String(named.characters) == "@beto hi @ana and @nobody")
        // The name and the real mention stand out; a name nobody was mentioned by stays plain.
        let strong = named.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }
            .map { String(named[$0.range].characters) }
        #expect(strong == ["@beto ", "@ana"])
    }

    // MARK: - A post's stamp and a friend's night

    @Test func stampComesFromThePost() {
        let post = PhotoPost(id: "p", owner: "o", startedAt: 1_800_000_000_000, takenAt: Date(),
                             mainURL: URL(string: "https://example.invalid/p.jpg")!, insetURL: nil,
                             drinkName: "Margarita", drinkIcon: "wine-outline", drinkNumber: 3, bac: 0.061)
        let night = SharedNight(startedAt: post.takenAt, endedAt: nil, lastDrinkAt: post.takenAt,
                                expiresAt: post.takenAt.addingTimeInterval(SharedNight.lifetime), samples: [0], drinks: [])
        let stamp = PostStampRow(post, night: night)
        #expect(stamp == PostStampRow(drinkName: "Margarita", drinkIcon: "wine-outline", drinkNumber: 3,
                                      takenAt: post.takenAt, out: 0, bac: 0.061))
    }

    @Test func onlyThePhotosASwipeAwayListenToTheirThreads() {
        let posts = (0..<5).map { number in
            PhotoPost(id: "p\(number)", owner: "o", startedAt: 1_800_000_000_000, takenAt: Date(),
                      mainURL: URL(string: "https://example.invalid/p.jpg")!, insetURL: nil,
                      drinkName: nil, drinkIcon: nil, drinkNumber: 0, bac: nil)
        }
        func nearby(_ posts: [PhotoPost], at index: Int) -> [NightKey] {
            PhotoPager(posts: posts, index: index, select: { _ in }).nearby
        }
        func keys(_ ids: String...) -> [NightKey] {
            ids.map { NightKey(owner: "o", startedAt: 1_800_000_000_000, photoId: $0) }
        }
        #expect(nearby(posts, at: 0) == keys("p0", "p1"))
        #expect(nearby(posts, at: 2) == keys("p1", "p2", "p3"))
        #expect(nearby(posts, at: 4) == keys("p3", "p4"))
        #expect(nearby([posts[0]], at: 0) == keys("p0"))
    }

    @Test func endedNightSaysHowLongAgo() {
        let now = Date()
        let start = now.addingTimeInterval(-5 * 3600)
        func ended(minutesAgo: Double) -> SharedNight {
            let end = now.addingTimeInterval(-minutesAgo * 60)
            return SharedNight(startedAt: start, endedAt: end, lastDrinkAt: end,
                               expiresAt: end.addingTimeInterval(SharedNight.lifetime), samples: [0], drinks: [])
        }
        #expect(FriendNightPeek.status(ended(minutesAgo: 120), now: now) == "Ended 2h ago")
        #expect(FriendNightPeek.status(ended(minutesAgo: 0), now: now) == "Ended just now")
        #expect(FriendNightPeek.status(ended(minutesAgo: 12), now: now) == "Ended 12m ago")
        let live = SharedNight(startedAt: now.addingTimeInterval(-95 * 60), endedAt: nil, lastDrinkAt: now,
                               expiresAt: now.addingTimeInterval(SharedNight.lifetime), samples: [0], drinks: [])
        #expect(FriendNightPeek.status(live, now: now) == "Live · 1h 35m")
    }
}
