//
//  CheersLogicTests.swift
//  siptrackTests
//

import Foundation
import Testing
@testable import siptrack

/// Direction A's "now": the ¡Salud! pairs, the invite to one, an ended night's photos on one card,
/// the out-tonight words.
@MainActor
struct CheersLogicTests {
    private let now = SocialShots.now
    private let night = SocialShots.night(startedMinutesAgo: 120, peak: 0.05)

    private func item(_ id: String, by profile: FriendProfile, minutesAgo: Double,
                      night: SharedNight? = nil, isMine: Bool = false) -> PhotoFeedItem {
        let night = night ?? self.night
        let post = PhotoPost(id: id, owner: profile.uid, startedAt: night.startedAtMs,
                             takenAt: now.addingTimeInterval(-minutesAgo * 60),
                             mainURL: URL(string: "https://shots.invalid/\(id).jpg")!, insetURL: nil,
                             drinkName: "Beer", drinkIcon: "beer-outline", drinkNumber: 1, bac: nil)
        return PhotoFeedItem(profile: profile, night: night, post: post, isMine: isMine)
    }

    // MARK: - Pairs

    @Test func photosMinutesApartMakeOnePair() {
        let mine = item("m1", by: SocialShots.me, minutesAgo: 10, isMine: true)
        let leo = item("a1", by: SocialShots.ana, minutesAgo: 8)
        let far = item("d1", by: SocialShots.diego, minutesAgo: 40)
        let pairs = Cheers.pairs(in: [mine, leo, far])
        #expect(pairs.map(\.id) == ["m1|a1"])
        #expect(pairs[0].at == leo.post.takenAt)
        #expect(pairs[0].newerPostId == "a1")
        #expect(abs(pairs[0].apart - 120) < 0.001)
    }

    @Test func eachFriendPhotoPairsOnceWithTheNearestOfMine() {
        let early = item("m1", by: SocialShots.me, minutesAgo: 14, isMine: true)
        let late = item("m2", by: SocialShots.me, minutesAgo: 11, isMine: true)
        let ana = item("a1", by: SocialShots.ana, minutesAgo: 10)
        let pairs = Cheers.pairs(in: [late, early, ana])
        #expect(pairs.map(\.id) == ["m2|a1"])
    }

    @Test func oneOfMinePairsOnceWithEachFriend() {
        let mine = item("m1", by: SocialShots.me, minutesAgo: 10, isMine: true)
        let ana1 = item("a1", by: SocialShots.ana, minutesAgo: 9)
        let ana2 = item("a2", by: SocialShots.ana, minutesAgo: 12)
        let diego = item("d1", by: SocialShots.diego, minutesAgo: 7)
        let pairs = Cheers.pairs(in: [mine, ana1, ana2, diego])
        // ana's nearer photo wins; diego pairs with the same photo of mine; newest first.
        #expect(pairs.map(\.id) == ["m1|d1", "m1|a1"])
    }

    @Test func friendsAloneMakeNoPair() {
        let ana = item("a1", by: SocialShots.ana, minutesAgo: 10)
        let diego = item("d1", by: SocialShots.diego, minutesAgo: 10)
        #expect(Cheers.pairs(in: [ana, diego]).isEmpty)
    }

    @Test func onlyAFreshPairNotShownYetComesUp() {
        let mine = item("m1", by: SocialShots.me, minutesAgo: 10, isMine: true)
        let ana = item("a1", by: SocialShots.ana, minutesAgo: 9)
        let pairs = Cheers.pairs(in: [mine, ana])
        #expect(Cheers.next(pairs, shown: [], now: now)?.id == "m1|a1")
        #expect(Cheers.next(pairs, shown: ["m1|a1"], now: now) == nil)
        // An hour later it only shows in the feed.
        #expect(Cheers.next(pairs, shown: [], now: now.addingTimeInterval(3600)) == nil)
    }

    @Test func shownPairsKeepTheNewestAndNoRepeat() {
        let raw = Cheers.encodeShown(["a", "b"], adding: "a")
        #expect(Cheers.decodeShown(raw) == ["b", "a"])
        #expect(Cheers.decodeShown("").isEmpty)
        let many = Cheers.encodeShown((0..<50).map(String.init), adding: "new", keep: 40)
        #expect(Cheers.decodeShown(many).count == 40)
        #expect(Cheers.decodeShown(many).last == "new")
    }

    // MARK: - The invite

    @Test func theInviteNamesALiveFriendOnlyWhileICanPost() {
        let row = SocialShots.liveRow
        // sofia has been out longest of the live ones; marco and lu have ended.
        #expect(Cheers.outTooFriend(row, iCanPost: true, paired: [], now: now)?.uid == "sofia")
        #expect(Cheers.outTooFriend(row, iCanPost: true, paired: ["sofia"], now: now)?.uid == "ana")
        #expect(Cheers.outTooFriend(row, iCanPost: false, paired: [], now: now) == nil)
        let ended = row.filter { !$0.night.isLive(now: now) }
        #expect(Cheers.outTooFriend(ended, iCanPost: true, paired: [], now: now) == nil)
    }

    @Test func copyNamesTheFriend() {
        #expect(Cheers.title(friend: "leo") == "¡Salud, leo!")
        #expect(Cheers.pairLine(friend: "leo", at: "23:50") == "You and leo · cheers at 23:50")
        #expect(Cheers.cheersButton(friend: "leo") == "Cheers on leo's photo")
        #expect(Cheers.apartLine(30).hasPrefix("You posted within a minute of each other."))
        #expect(Cheers.apartLine(60).hasPrefix("You posted a minute apart."))
        #expect(Cheers.apartLine(180).hasPrefix("You posted 3 minutes apart."))
    }

    // MARK: - An ended night on one card

    @Test func liveNightsShowEachPhotoAndAnEndedNightIsOneCardFromItsFirstPhoto() {
        let ended = SocialShots.night(startedMinutesAgo: 300, endedMinutesAgo: 40, peak: 0.06)
        let ana2 = item("a2", by: SocialShots.ana, minutesAgo: 20)
        let ana1 = item("a1", by: SocialShots.ana, minutesAgo: 60)
        let diego3 = item("d3", by: SocialShots.diego, minutesAgo: 90, night: ended)
        let diego2 = item("d2", by: SocialShots.diego, minutesAgo: 150, night: ended)
        let diego1 = item("d1", by: SocialShots.diego, minutesAgo: 240, night: ended)
        let cards = FeedCards.cards([ana2, ana1, diego3, diego2, diego1], now: now)
        // Diego's card sits at his night's end, 40 minutes ago, between Ana's two live photos.
        #expect(cards.map(\.id) == ["a2", "d3", "a1"])
        #expect(cards[0].pages.map(\.id) == ["a2"])
        #expect(cards[1].pages.map(\.id) == ["d1", "d2", "d3"])
        #expect(cards[1].lead.id == "d3")
        #expect(cards[1].at == ended.endedAt)
        let ids = FeedCards.cardIds(cards)
        #expect(ids["d1"] == "d3")
        #expect(ids["d3"] == "d3")
        #expect(ids["a1"] == "a1")
    }

    @Test func photosLoadAheadFromAFoldedCardsFirstPhotoNotItsNewest() {
        let ended = SocialShots.night(startedMinutesAgo: 300, endedMinutesAgo: 40, peak: 0.06)
        let posts = [item("a2", by: SocialShots.ana, minutesAgo: 20), item("a1", by: SocialShots.ana, minutesAgo: 60),
                     item("d3", by: SocialShots.diego, minutesAgo: 90, night: ended),
                     item("d2", by: SocialShots.diego, minutesAgo: 150, night: ended),
                     item("d1", by: SocialShots.diego, minutesAgo: 240, night: ended)]
        let order = FeedCards.loadOrder(FeedCards.cards(posts, now: now))
        // Diego's card: its first photo, then the second a swipe away; the third waits.
        #expect(order.map(\.id) == ["a2", "d1", "d2", "a1"])
        #expect(FeedPhotoPrefetch.first(order, count: 2).map(\.id) == ["a2", "d1"])
        #expect(FeedPhotoPrefetch.posts(after: "d1", in: order).map(\.id) == ["d2", "a1"])
    }

    @Test func anEndedNightOfOnePhotoIsAPlainCardAtThePhotosTime() {
        let ended = SocialShots.night(startedMinutesAgo: 300, endedMinutesAgo: 10, peak: 0.03)
        let only = item("m1", by: SocialShots.marco, minutesAgo: 200, night: ended)
        let live = item("a1", by: SocialShots.ana, minutesAgo: 60)
        let cards = FeedCards.cards([live, only], now: now)
        #expect(cards.map(\.id) == ["a1", "m1"])
        #expect(cards[1].pages.map(\.id) == ["m1"])
        #expect(cards[1].at == only.post.takenAt)
    }

    @Test func aNightThatEndsFoldsIntoTheCardOfItsNewestPhoto() {
        var over = night
        over.endedAt = now.addingTimeInterval(-5 * 60)
        let live = [item("a3", by: SocialShots.ana, minutesAgo: 10), item("a2", by: SocialShots.ana, minutesAgo: 50),
                    item("a1", by: SocialShots.ana, minutesAgo: 90)]
        let ended = live.map { PhotoFeedItem(profile: $0.profile, night: over, post: $0.post, isMine: $0.isMine) }
        #expect(FeedCards.cards(live, now: now).map(\.id) == ["a3", "a2", "a1"])
        let folded = FeedCards.cards(ended, now: now)
        // The newest photo's card stays where it was, and now opens on the night's first photo.
        #expect(folded.map(\.id) == ["a3"])
        #expect(folded[0].pages.map(\.id) == ["a1", "a2", "a3"])
    }

    @Test func twoEndedNightsOfOneFriendAreTwoCards() {
        let earlier = SocialShots.night(startedMinutesAgo: 900, endedMinutesAgo: 700, peak: 0.04)
        let later = SocialShots.night(startedMinutesAgo: 300, endedMinutesAgo: 100, peak: 0.05)
        let posts = [item("l2", by: SocialShots.ana, minutesAgo: 150, night: later),
                     item("l1", by: SocialShots.ana, minutesAgo: 250, night: later),
                     item("e2", by: SocialShots.ana, minutesAgo: 750, night: earlier),
                     item("e1", by: SocialShots.ana, minutesAgo: 850, night: earlier)]
        let cards = FeedCards.cards(posts, now: now)
        #expect(cards.map(\.id) == ["l2", "e2"])
        #expect(cards.map { $0.pages.map(\.id) } == [["l1", "l2"], ["e1", "e2"]])
    }

    // MARK: - Out tonight

    @Test func outTonightSaysWhoAndForHowLongNeverBAC() {
        #expect(OutTonightCopy.heading(liveCount: 3) == "Out tonight · 3")
        #expect(OutTonightCopy.heading(liveCount: 0) == LiveNowHeading.title(anyLive: false))
        #expect(OutTonightCopy.timeOut(since: now.addingTimeInterval(-40 * 60), now: now) == "40 min")
        #expect(OutTonightCopy.timeOut(since: now.addingTimeInterval(-125 * 60), now: now) == "2 h")
        #expect(OutTonightCopy.spokenTimeOut(since: now.addingTimeInterval(-60), now: now) == "out for 1 minute")
        #expect(OutTonightCopy.spokenTimeOut(since: now.addingTimeInterval(-3700), now: now) == "out for 1 hour")
    }
}
