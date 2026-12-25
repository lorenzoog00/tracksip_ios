//
//  FriendsLayoutTests.swift
//  siptrackTests
//

import Foundation
import Testing
@testable import siptrack

/// What the Friends screen lists and in which order, and what each person's button does,
/// decided from a snapshot with no store and no Firebase.
@MainActor
struct FriendsLayoutTests {
    private let ana = FriendsSamples.profile("ana")
    private let beto = FriendsSamples.profile("beto")
    private let zoe = FriendsSamples.profile("zoe")

    private func suggestion(_ profile: FriendProfile) -> PersonSuggestion {
        PersonSuggestion(profile: profile, reason: .mutualFriends(count: 2, via: "ana"))
    }

    private func request(_ profile: FriendProfile) -> PendingRequest {
        PendingRequest(profile: profile, createdAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    // MARK: - Your friends

    @Test func friendsListLiveFirstThenByUsername() {
        let ordered = FriendsLayout.orderedFriends([zoe, ana, beto], liveUids: [zoe.uid])
        #expect(ordered == [zoe, ana, beto])
        // Nobody live: by username alone, whatever the order they came in.
        #expect(FriendsLayout.orderedFriends([zoe, beto, ana], liveUids: []) == [ana, beto, zoe])
    }

    // MARK: - Suggestions and contacts

    @Test func suggestionsDropMeBlockedFriendsAndContactMatches() {
        let me = FriendsSamples.profile("me")
        let blocked = FriendsSamples.profile("blocked")
        let friend = FriendsSamples.profile("friend")
        let contact = FriendsSamples.profile("contact")
        let stranger = FriendsSamples.profile("stranger")
        let snapshot = FriendsSnapshot(myUid: me.uid, me: me, friends: [friend], blocked: [blocked])

        let all = [me, blocked, friend, contact, stranger].map { suggestion($0) }
        let shown = FriendsLayout.suggestions(all, snapshot: snapshot, contactMatches: [contact])
        #expect(shown.map { $0.profile } == [stranger])
    }

    /// Someone blocked whose profile has not loaded is still left out.
    @Test func suggestionsDropSomeoneBlockedWhoseProfileIsNotLoaded() {
        let stranger = FriendsSamples.profile("stranger")
        let snapshot = FriendsSnapshot(blockedUids: [stranger.uid])
        #expect(FriendsLayout.suggestions([suggestion(stranger)], snapshot: snapshot, contactMatches: []).isEmpty)
    }

    /// A list that names someone twice draws them once: two rows with one id misdraw.
    @Test func aPersonSuggestedTwiceIsListedOnce() {
        let shown = FriendsLayout.suggestions([suggestion(ana), suggestion(beto), suggestion(ana)],
                                              snapshot: FriendsSnapshot(), contactMatches: [])
        #expect(shown.map { $0.profile } == [ana, beto])
    }

    /// Suggestions load once; a request accepted since then takes the person out.
    @Test func someoneWhoBecameAFriendAfterSuggestionsLoadedIsDropped() {
        let loaded = [suggestion(ana), suggestion(beto)]
        let before = FriendsLayout.suggestions(loaded, snapshot: FriendsSnapshot(), contactMatches: [])
        #expect(before.map { $0.profile } == [ana, beto])
        let after = FriendsLayout.suggestions(loaded, snapshot: FriendsSnapshot(friends: [ana]), contactMatches: [])
        #expect(after.map { $0.profile } == [beto])
    }

    @Test func contactMatchesDropFriendsAndBlocked() {
        let me = FriendsSamples.profile("me")
        let friend = FriendsSamples.profile("friend")
        let blocked = FriendsSamples.profile("blocked")
        let result = ContactMatchResult(
            profiles: [me, friend, blocked, ana, ana].map { FriendsSamples.saved($0) },
            onTrackSip: [])
        let snapshot = FriendsSnapshot(myUid: me.uid, me: me, friends: [friend], blocked: [blocked])
        #expect(FriendsLayout.contactMatches(result, snapshot: snapshot) == [ana])
    }

    // MARK: - Requests

    /// A request being declined goes at once; one I sent and took back does too.
    @Test func requestsFollowTheButtonBeforeTheServerAnswers() {
        let snapshot = FriendsSnapshot(incoming: [request(ana), request(beto)], outgoing: [zoe])
        let waiting = FriendsLayout.requests(snapshot) { uid in
            uid == self.zoe.uid ? .pending : .accept
        }
        #expect(waiting.incoming.map(\.profile) == [ana, beto])
        #expect(waiting.outgoing == [zoe])

        // Ana declined (her row reads Add again), Zoe's request cancelled.
        let after = FriendsLayout.requests(snapshot) { uid in
            uid == self.beto.uid ? .accept : .add
        }
        #expect(after.incoming.map(\.profile) == [beto])
        #expect(after.outgoing.isEmpty)
    }

    /// Accepted, the row stays (with the way to the profile) until they are listed as a friend.
    @Test func anAcceptedRequestStaysUntilTheyAreListedAsAFriend() {
        let pending = FriendsSnapshot(incoming: [request(ana)])
        let stillShown = FriendsLayout.requests(pending) { _ in .friend }
        #expect(stillShown.incoming.map(\.profile) == [ana])

        let listed = FriendsSnapshot(friends: [ana], incoming: [request(ana)])
        let gone = FriendsLayout.requests(listed) { _ in .friend }
        #expect(gone.incoming.isEmpty)
    }

    // MARK: - How many rows

    @Test func aSectionShowsItsFirstRowsAndSaysWhenThereAreMore() {
        let five = [1, 2, 3, 4, 5]
        let page = FriendsLayout.page(five, limit: FriendsLayout.suggestionRows)
        #expect(page.shown == [1, 2, 3])
        #expect(page.hasMore)

        let all = FriendsLayout.page(five, limit: FriendsLayout.friendRows)
        #expect(all.shown == five)
        #expect(!all.hasMore)

        #expect(FriendsLayout.contactMatchRows == 3)
        #expect(FriendsLayout.inviteRows == 2)
        #expect(FriendsLayout.suggestionRows == 3)
        #expect(FriendsLayout.friendRows == 5)
    }

    @Test func noFriendsShowsOnlyWithNoFriendsAndNoRequests() {
        #expect(FriendsLayout.showsNoFriends(FriendsSnapshot()))
        #expect(!FriendsLayout.showsNoFriends(FriendsSnapshot(friends: [ana])))
        #expect(!FriendsLayout.showsNoFriends(FriendsSnapshot(incoming: [request(ana)])))
        #expect(!FriendsLayout.showsNoFriends(FriendsSnapshot(outgoing: [ana])))
        // Before the profile has answered nothing is known yet.
        #expect(!FriendsLayout.showsNoFriends(FriendsSnapshot(profileLoaded: false)))
    }

    // MARK: - The search field

    /// A name is not unique, so the @username always shows with one.
    @Test func aRowShowsTheNameOverTheUsername() {
        let named = FriendsSamples.profile("ana", name: "Ana Paula")
        #expect(FriendsLayout.rowTitle(named) == "Ana Paula")
        #expect(FriendsLayout.rowDetail(named, detail: nil) == "@ana")
        #expect(FriendsLayout.rowDetail(named, detail: "In your contacts") == "@ana · In your contacts")
    }

    @Test func aRowWithoutANameShowsTheUsernameOnce() {
        let unnamed = FriendsSamples.profile("ana")
        #expect(FriendsLayout.rowTitle(unnamed) == "@ana")
        #expect(FriendsLayout.rowDetail(unnamed, detail: nil) == nil)
        #expect(FriendsLayout.rowDetail(unnamed, detail: "In your contacts") == "In your contacts")
    }

    @Test func theContactsListFiltersByNameAndUsername() {
        let ana = FriendsSamples.profile("anap", name: "Ana Paula")
        let diego = FriendsSamples.profile("diego")
        let santi = FriendsSamples.contact("c2", "Santi Gómez", "+525500000002")
        let zoe = FriendsSamples.contact("c3", "Zoe", "+525500000003")
        #expect(FriendsLayout.filter(people: [ana, diego], query: " ") == [ana, diego])
        #expect(FriendsLayout.filter(people: [ana, diego], query: "paula") == [ana])
        #expect(FriendsLayout.filter(people: [ana, diego], query: "@DIE") == [diego])
        #expect(FriendsLayout.filter(contacts: [santi, zoe], query: "") == [santi, zoe])
        #expect(FriendsLayout.filter(contacts: [santi, zoe], query: "gomez") == [santi])
    }

    @Test func strippedQuery() {
        #expect(FriendsLayout.strippedQuery("@an") == "an")
        #expect(FriendsLayout.strippedQuery(" a ") == nil)
        #expect(FriendsLayout.strippedQuery("@a") == nil)
        #expect(FriendsLayout.strippedQuery("Ana") == "Ana")
        #expect(FriendsLayout.strippedQuery("  @ana  ") == "ana")
        #expect(FriendsLayout.strippedQuery("") == nil)
    }

    // MARK: - The row's button

    @Test func rowActionForEachRelation() {
        #expect(FriendRowAction(.add) == .add)
        #expect(FriendRowAction(.pending) == .pending)
        #expect(FriendRowAction(.accept) == .accept)
        #expect(FriendRowAction(.friend) == .open)

        #expect(FriendRowAction.add.title == "Add")
        #expect(FriendRowAction.pending.title == "Pending")
        #expect(FriendRowAction.accept.title == "Accept")
        #expect(FriendRowAction.open.title == nil)

        // What the notice says when the server refuses.
        #expect(FriendRowAction.add.failureTitle == "Couldn't update request")
        #expect(FriendRowAction.accept.failureTitle == "Couldn't update request")
        #expect(FriendRowAction.pending.failureTitle == "Couldn't cancel request")
    }

    /// Accepting finishes something; asking and taking it back only take effect in place.
    @Test func onlyAcceptingFeelsLikeSuccess() {
        guard case .success = FriendRowAction.accept.haptic else {
            Issue.record("Accepting should feel like success")
            return
        }
        for action in [FriendRowAction.add, .pending] {
            guard case .light = action.haptic else {
                Issue.record("\(action) should be a light tap")
                continue
            }
        }
    }

    // MARK: - The sheet that adds a number

    @Test func aNumberAddedIsCheckedOnceItsSheetHasGone() {
        var sheet = AddPhoneSheet(isUp: true)
        sheet.owesCheck = true
        let whileUp = sheet.takeCheck()
        sheet.isUp = false
        let onceGone = sheet.takeCheck()
        let again = sheet.takeCheck()
        #expect([whileUp, onceGone, again] == [false, true, false])
    }

    /// Swiped away while the code was being confirmed: the sheet goes first, then the number comes.
    @Test func aNumberConfirmedAfterItsSheetWentIsCheckedAtOnce() {
        var sheet = AddPhoneSheet(isUp: true)
        sheet.isUp = false
        let onDismiss = sheet.takeCheck()
        sheet.owesCheck = true
        let whenConfirmed = sheet.takeCheck()
        #expect([onDismiss, whenConfirmed] == [false, true])
    }

    @Test func performCallsTheStoreOnceWithThePerson() async throws {
        let add = FakeFriendActing()
        try await FriendRowAction.add.perform(on: "u1", with: add)
        #expect(add.calls == [.sendRequest("u1")])

        let accept = FakeFriendActing()
        try await FriendRowAction.accept.perform(on: "u1", with: accept)
        #expect(accept.calls == [.respond("u1", accept: true)])

        let cancel = FakeFriendActing()
        try await FriendRowAction.pending.perform(on: "u1", with: cancel)
        #expect(cancel.calls == [.cancelRequest("u1")])

        let open = FakeFriendActing()
        try await FriendRowAction.open.perform(on: "u1", with: open)
        #expect(open.calls.isEmpty)
    }

    /// A failure reaches the caller, which shows it.
    @Test func performPassesAFailureOn() async {
        let failing = FakeFriendActing()
        failing.error = FriendsTestError()
        await #expect(throws: FriendsTestError.self) {
            try await FriendRowAction.add.perform(on: "u1", with: failing)
        }
        #expect(failing.calls == [.sendRequest("u1")])
    }
}
