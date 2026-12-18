//
//  CheersLogicTests.swift
//  siptrackTests
//

import CoreGraphics
import Foundation
import Testing
@testable import siptrack

/// Direction A's "now": the ¡Salud! pairs, the invite to one, a night's photos as one card, the
/// page turns and the out-tonight words.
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

    // MARK: - A night's photos as one card

    @Test func aNightsPhotosAreOneCardLedByTheNewest() {
        let other = SocialShots.night(startedMinutesAgo: 30, peak: 0.02)
        let first = item("a1", by: SocialShots.ana, minutesAgo: 90)
        let second = item("a2", by: SocialShots.ana, minutesAgo: 60)
        let third = item("a3", by: SocialShots.ana, minutesAgo: 20)
        let otherNight = item("a4", by: SocialShots.ana, minutesAgo: 70, night: other)
        let diego = item("d1", by: SocialShots.diego, minutesAgo: 80)
        let all = [third, second, first, otherNight, diego]
        #expect(NightPhotoPages.leads(all).map(\.id) == ["a3", "a4", "d1"])
        #expect(NightPhotoPages.pages(of: third, in: all).map(\.id) == ["a3", "a2", "a1"])
        #expect(NightPhotoPages.pages(of: diego, in: all).map(\.id) == ["d1"])
        let leads = NightPhotoPages.leadIds(all)
        #expect(leads["a1"] == "a3")
        #expect(leads["a3"] == "a3")
        #expect(leads["a4"] == "a4")
    }

    @Test func aSidewaysDragTurnsAPageOnlyPastAQuarter() {
        #expect(PhotoPaging.isSideways(CGSize(width: -40, height: 10)))
        #expect(!PhotoPaging.isSideways(CGSize(width: 10, height: -40)))
        // A swipe to the left goes to the next (earlier) photo, to the right back.
        #expect(PhotoPaging.step(translation: -100, predicted: -100, width: 343) == 1)
        #expect(PhotoPaging.step(translation: 100, predicted: 100, width: 343) == -1)
        #expect(PhotoPaging.step(translation: -40, predicted: -40, width: 343) == 0)
        // A flick counts by where it would carry the photo.
        #expect(PhotoPaging.step(translation: -40, predicted: -300, width: 343) == 1)
        // Past either end the photo follows a third of the way; in between all of it.
        #expect(PhotoPaging.offset(30, index: 0, count: 3) == 10)
        #expect(PhotoPaging.offset(-30, index: 2, count: 3) == -10)
        #expect(PhotoPaging.offset(-30, index: 0, count: 3) == -30)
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
