//
//  FriendLinkTests.swift
//  siptrackTests
//

import Testing
import Foundation
@testable import siptrack

// @MainActor: see CeilingCrossingTests.
@MainActor
struct FriendLinkTests {
    private func name(_ s: String) -> String? {
        URL(string: s).flatMap { FriendLink.username(from: $0) }
    }

    @Test func universalLink() {
        #expect(name("https://tracksip.online/u/lorenzo") == "lorenzo")
        #expect(name("https://tracksip.online/u/lo.re_n9") == "lo.re_n9")
        #expect(name("https://www.tracksip.online/u/lorenzo") == "lorenzo")
    }

    @Test func legacyLooqsLinkStillOpens() {
        #expect(name("https://looqs.online/siptrack/u/lorenzo") == "lorenzo")
        #expect(name("https://looqs.online/u/lorenzo") == nil)
        #expect(name("https://tracksip.online/siptrack/u/lorenzo") == nil)
    }

    @Test func customScheme() {
        #expect(name("siptrack://u/lorenzo") == "lorenzo")
    }

    @Test func uppercaseIsLowercased() {
        #expect(name("https://tracksip.online/u/LoRenzo") == "lorenzo")
        #expect(name("siptrack://u/LOREN") == "loren")
    }

    @Test func trailingSlash() {
        #expect(name("https://tracksip.online/u/lorenzo/") == "lorenzo")
        #expect(name("siptrack://u/lorenzo/") == "lorenzo")
    }

    @Test func invalidCharacters() {
        #expect(name("https://tracksip.online/u/lor-enzo") == nil)
        #expect(name("https://tracksip.online/u/lor%20enzo") == nil)
        #expect(name("siptrack://u/lorenzo!") == nil)
    }

    @Test func lengthLimits() {
        #expect(name("https://tracksip.online/u/ab") == nil)
        #expect(name("https://tracksip.online/u/abc") == "abc")
        #expect(name("https://tracksip.online/u/" + String(repeating: "a", count: 20)) != nil)
        #expect(name("https://tracksip.online/u/" + String(repeating: "a", count: 21)) == nil)
    }

    @Test func otherHostsAndPaths() {
        #expect(name("https://example.com/u/lorenzo") == nil)
        #expect(name("https://tracksip.online/x/lorenzo") == nil)
        #expect(name("https://tracksip.online/u/lorenzo/extra") == nil)
        #expect(name("https://tracksip.online/u") == nil)
        #expect(name("http://tracksip.online/u/lorenzo") == nil)
        #expect(name("siptrack://camera?event=abc") == nil)
        #expect(name("siptrack://x/lorenzo") == nil)
    }

    @Test func roundTrip() {
        let url = FriendLink.shareURL(for: "lo.re_n9")
        #expect(url.absoluteString == "https://tracksip.online/u/lo.re_n9")
        #expect(FriendLink.username(from: url) == "lo.re_n9")
    }

    // MARK: - Push routes

    @Test func pushRoutes() {
        #expect(PushRoute(userInfo: ["aps": [:]]) == .friends)
        #expect(PushRoute(userInfo: ["route": "friends"]) == .friends)
        #expect(PushRoute(userInfo: ["route": "add", "username": "Ana_9"]) == .add(username: "ana_9"))
        // A malformed name never reaches the add sheet.
        #expect(PushRoute(userInfo: ["route": "add", "username": "no spaces"]) == .social)
        #expect(PushRoute(userInfo: ["route": "add"]) == .social)
        #expect(PushRoute(userInfo: ["route": "social"]) == .social)
        // An update announcement (scripts/announce-update.mjs) opens the App Store.
        #expect(PushRoute(userInfo: ["route": "update"]) == .appStore)
        // Reactions, comments, replies and mentions open that photo's comment sheet.
        func thread(owner: Any?, startedAt: Any?) -> PushRoute {
            var info: [AnyHashable: Any] = ["route": "thread", "photo_id": "p1"]
            if let owner { info["owner"] = owner }
            if let startedAt { info["started_at"] = startedAt }
            return PushRoute(userInfo: info)
        }
        let opened = PushRoute.thread(owner: "A", startedAt: 1700000000000, photoId: "p1")
        #expect(thread(owner: "A", startedAt: 1700000000000) == opened)
        #expect(thread(owner: "A", startedAt: 1700000000000.0) == opened)
        #expect(thread(owner: "A", startedAt: Int64(1700000000000)) == opened)
        #expect(thread(owner: "A", startedAt: NSNumber(value: 1700000000000)) == opened)
        #expect(thread(owner: nil, startedAt: 1700000000000) == .social)
        #expect(thread(owner: "", startedAt: 1700000000000) == .social)
        #expect(thread(owner: "A", startedAt: nil) == .social)
        #expect(thread(owner: "A", startedAt: "1700000000000") == .social)
    }

    // MARK: - Notification switches

    @Test func notificationPrefsDefaultToOn() {
        #expect(NotificationPrefs(data: [:]) == .allOn)
        #expect(NotificationPrefs.allOn.friendNights)
        #expect(NotificationPrefs.allOn.reactions && NotificationPrefs.allOn.comments && NotificationPrefs.allOn.replies)
        // Anything but a bool reads as on, like a missing key.
        #expect(NotificationPrefs(data: ["friend_nights": "off"]) == .allOn)
    }

    @Test func notificationPrefsReadEachSwitch() {
        let nights = NotificationPrefs(data: ["friend_nights": false])
        #expect(!nights.friendNights)
        #expect(nights.reactions && nights.comments && nights.replies)
        let others = NotificationPrefs(data: ["reactions": false, "comments": false, "replies": false])
        #expect(others.friendNights)
        #expect(!others.reactions && !others.comments && !others.replies)
    }

    @Test func pushFeaturesIncludeFriendNights() {
        // Without "nights" the server sends no friend-started-a-night pushes.
        #expect(FirebaseManager.pushFeatures.contains("nights"))
        #expect(FirebaseManager.pushFeatures.contains("threads"))
        // Without "activity" the server sends no app badge and no activity row ids.
        #expect(FirebaseManager.pushFeatures.contains("activity"))
    }

    // MARK: - Suggestions

    private func suggestion(_ reason: PersonSuggestion.Reason) -> PersonSuggestion {
        PersonSuggestion(
            profile: FriendProfile(uid: "u", username: "u", photoURL: nil, avatarColor: "#fff"),
            reason: reason
        )
    }

    @Test func suggestionSubtitles() {
        #expect(suggestion(.contact).subtitle == "In your contacts")
        #expect(suggestion(.mutualFriends(count: 1, via: "beto")).subtitle == "Friends with @beto")
        #expect(suggestion(.mutualFriends(count: 2, via: "beto")).subtitle == "Friends with @beto and 1 other")
        #expect(suggestion(.mutualFriends(count: 4, via: "beto")).subtitle == "Friends with @beto and 3 others")
        #expect(suggestion(.mutualFriends(count: 3, via: nil)).subtitle == "3 friends in common")
    }

    @Test func visibleSuggestionsDropMeAndBlockedPeople() {
        let people = ["me", "blocked", "ok"].map { uid in
            PersonSuggestion(
                profile: FriendProfile(uid: uid, username: uid, photoURL: nil, avatarColor: "#fff"),
                reason: .contact
            )
        }
        let shown = PersonSuggestion.visible(people, myUid: "me", blocked: ["blocked"])
        #expect(shown.map(\.id) == ["ok"])
        // Signed out: nobody is "me", blocks still apply.
        #expect(PersonSuggestion.visible(people, myUid: nil, blocked: ["blocked"]).map(\.id) == ["me", "ok"])
    }

    // MARK: - Profile cards

    /// A callable's profile card (searchUsers, suggestFriends, matchContacts) and a
    /// `public_profiles` doc parse the same way: the name trimmed, and a missing,
    /// null, blank or non-string name is no name.
    @Test func nameIsParsedAndBlankIsNil() throws {
        let row: [String: Any] = [
            "uid": "u1", "username": "lorenzo", "name": "Lorenzo Orozco",
            "photo_url": "https://example.com/l.jpg", "avatar_color": "#FF8800"
        ]
        let profile = try #require(FirebaseManager.friendProfile(row))
        #expect(profile.name == "Lorenzo Orozco")
        #expect(profile == FriendProfile(uid: "u1", username: "lorenzo",
                                         photoURL: URL(string: "https://example.com/l.jpg"),
                                         avatarColor: "#FF8800", name: "Lorenzo Orozco"))

        func parsedName(_ name: Any?) -> String? {
            var r: [String: Any] = ["uid": "u1", "username": "lorenzo"]
            if let name { r["name"] = name }
            return FirebaseManager.friendProfile(r)?.name
        }
        #expect(parsedName(nil) == nil)
        #expect(parsedName(NSNull()) == nil)
        #expect(parsedName("") == nil)
        #expect(parsedName("   \n ") == nil)
        #expect(parsedName(42) == nil)
        #expect(parsedName("  Ana López ") == "Ana López")
        #expect(FirebaseManager.friendProfile(["uid": "u1", "username": "lorenzo"]) != nil)

        // A doc has no "uid" key: its id is passed in, and wins over a stray one.
        let doc = try #require(FriendProfile.parse(["username": "ana", "name": " Ana "], uid: "doc-id"))
        #expect(doc.uid == "doc-id")
        #expect(doc.name == "Ana")
        #expect(FriendProfile.parse(["uid": "other", "username": "ana"], uid: "doc-id")?.uid == "doc-id")

        // No username, or a card without a uid: not a profile.
        #expect(FirebaseManager.friendProfile(["uid": "u1", "name": "Lorenzo"]) == nil)
        #expect(FirebaseManager.friendProfile(["username": "lorenzo"]) == nil)
    }

    // MARK: - A friend's chart

    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func shared(ended: Bool) -> SharedNight {
        SharedNight(
            startedAt: start,
            endedAt: ended ? start.addingTimeInterval(1500) : nil,
            lastDrinkAt: start.addingTimeInterval(300),
            expiresAt: start.addingTimeInterval(90_000),
            samples: [0, 0.03, 0.05, 0.04, 0.02, 0],
            drinks: [
                SharedDrink(name: "Beer", icon: "beer-outline", at: start.addingTimeInterval(60)),
                SharedDrink(name: "Beer", icon: "beer-outline", at: start.addingTimeInterval(120)),
                SharedDrink(name: "Tequila", icon: "flask-outline", at: start.addingTimeInterval(300)),
            ]
        )
    }

    @Test func liveFriendChartSplitsAtNow() {
        let now = start.addingTimeInterval(700)
        let data = NightBACChartData(shared: shared(ended: false), now: now)
        #expect(!data.isFinished)
        #expect(data.start == start)
        #expect(data.current.date == now)
        #expect(data.history.allSatisfy { $0.date <= now })
        #expect(data.projection.allSatisfy { $0.date >= now })
        #expect(data.end == start.addingTimeInterval(1500))
        #expect(data.hours.count == 1)
        #expect(data.hours[0].summary == "Beer ×2 · Tequila ×1")
    }

    @Test func friendChartCoversAtMost48HoursBeforeTheCut() {
        // A live night that claims to have started three years ago.
        let now = start.addingTimeInterval(3 * 365 * 86400)
        let ancient = SharedNight(
            startedAt: start, endedAt: nil, lastDrinkAt: start,
            expiresAt: now.addingTimeInterval(3600), samples: [0, 0.03, 0.05], drinks: [
                SharedDrink(name: "Beer", icon: "beer-outline", at: start.addingTimeInterval(60))
            ]
        )
        let data = NightBACChartData(shared: ancient, now: now)
        #expect(data.start == now.addingTimeInterval(-48 * 3600))
        #expect(data.history.allSatisfy { $0.date >= data.start })
        #expect(data.end.timeIntervalSince(data.start) <= 48 * 3600 + 3600)
        #expect(data.hours.isEmpty)
        #expect(data.yMax.isFinite)
    }

    @Test func endedFriendChartStopsAtClose() {
        let data = NightBACChartData(shared: shared(ended: true), now: start.addingTimeInterval(80_000))
        #expect(data.isFinished)
        #expect(data.current.date == start.addingTimeInterval(1500))
        #expect(data.history.first?.date == start)
    }
}

// @MainActor: see CeilingCrossingTests.
@MainActor
struct PendingFriendActionsTests {
    private let allStates: [PendingFriendActions.RowState] = [.add, .pending, .friend, .accept]

    @Test func acceptShowsFriendUntilEnded() {
        var pending = PendingFriendActions()
        pending.begin(.accepted, for: "u1")
        #expect(pending.overlay(.accept, for: "u1") == .friend)
        pending.end(for: "u1")
        #expect(pending.overlay(.accept, for: "u1") == .accept)
    }

    @Test func requestShowsPending() {
        var pending = PendingFriendActions()
        pending.begin(.requested, for: "u1")
        #expect(pending.overlay(.add, for: "u1") == .pending)
    }

    @Test func unknownUidIsUnchanged() {
        var pending = PendingFriendActions()
        pending.begin(.accepted, for: "u1")
        for state in allStates {
            #expect(pending.overlay(state, for: "u2") == state)
        }
        #expect(!pending.isPending("u2"))
    }

    @Test func declineAndCancelShowAdd() {
        var pending = PendingFriendActions()
        pending.begin(.declined, for: "in")
        pending.begin(.cancelled, for: "out")
        #expect(pending.overlay(.accept, for: "in") == .add)
        #expect(pending.overlay(.pending, for: "out") == .add)
    }

    /// The request doc and the friendship come through different listeners, in
    /// either order: an accepted row must not flash "Add" in between.
    @Test func acceptStaysFriendWhileListenersCatchUp() {
        var pending = PendingFriendActions()
        pending.begin(.accepted, for: "u1")
        #expect(pending.overlay(.add, for: "u1") == .friend)
        #expect(pending.overlay(.friend, for: "u1") == .friend)
    }

    /// Asking someone who had already asked me makes us friends on the server.
    @Test func requestToSomeoneWhoAskedMeShowsFriend() {
        var pending = PendingFriendActions()
        pending.begin(.requested, for: "u1")
        #expect(pending.overlay(.accept, for: "u1") == .friend)
        #expect(pending.overlay(.friend, for: "u1") == .friend)
    }

    @Test func failedCallRollsBack() {
        var pending = PendingFriendActions()
        let ticket = pending.begin(.requested, for: "u1")
        #expect(pending.isPending("u1"))
        pending.end(for: "u1", ticket: ticket)
        #expect(!pending.isPending("u1"))
        #expect(pending.overlay(.add, for: "u1") == .add)
    }

    @Test func olderCallFinishingLateLeavesNewerAlone() {
        var pending = PendingFriendActions()
        let first = pending.begin(.requested, for: "u1")
        pending.begin(.cancelled, for: "u1")
        pending.end(for: "u1", ticket: first)
        #expect(pending.overlay(.pending, for: "u1") == .add)
        let waiting = pending.succeed(.requested, for: "u1", ticket: first, listened: .add)
        #expect(!waiting)
        #expect(pending.action(for: "u1") == .cancelled)
    }

    @Test func successWaitsForListeners() {
        var pending = PendingFriendActions()
        let ticket = pending.begin(.accepted, for: "u1")
        let waiting = pending.succeed(.accepted, for: "u1", ticket: ticket, listened: .accept)
        #expect(waiting)
        #expect(pending.overlay(.accept, for: "u1") == .friend)
        pending.settle(["u1": .accept])
        #expect(pending.isPending("u1"))
        pending.settle(["u1": .friend])
        #expect(!pending.isPending("u1"))
    }

    @Test func successTheListenersAlreadyShowEndsAtOnce() {
        var pending = PendingFriendActions()
        let ticket = pending.begin(.declined, for: "u1")
        let waiting = pending.succeed(.declined, for: "u1", ticket: ticket, listened: .add)
        #expect(!waiting)
        #expect(!pending.isPending("u1"))
    }

    @Test func requestThatMadeFriendsWaitsForTheFriendship() {
        var pending = PendingFriendActions()
        let ticket = pending.begin(.requested, for: "u1")
        let waiting = pending.succeed(.accepted, for: "u1", ticket: ticket, listened: .accept)
        #expect(waiting)
        #expect(pending.action(for: "u1") == .accepted)
        #expect(pending.overlay(.accept, for: "u1") == .friend)
        // Their request is gone, the friendship not in yet.
        pending.settle(["u1": .add])
        #expect(pending.isPending("u1"))
        pending.settle(["u1": .friend])
        #expect(!pending.isPending("u1"))
    }

    @Test func settleLeavesOtherUidsAlone() {
        var pending = PendingFriendActions()
        pending.begin(.cancelled, for: "u1")
        pending.begin(.requested, for: "u2")
        pending.settle(["u1": .add, "u2": .add])
        #expect(!pending.isPending("u1"))
        #expect(pending.isPending("u2"))
        #expect(!pending.isEmpty)
    }

    @Test func reflectedOnlyOnceTheListenersShowIt() {
        #expect(!PendingFriendActions.isReflected(.requested, in: .add))
        #expect(PendingFriendActions.isReflected(.requested, in: .pending))
        #expect(PendingFriendActions.isReflected(.requested, in: .friend))
        #expect(!PendingFriendActions.isReflected(.accepted, in: .accept))
        #expect(!PendingFriendActions.isReflected(.accepted, in: .add))
        #expect(PendingFriendActions.isReflected(.accepted, in: .friend))
        #expect(!PendingFriendActions.isReflected(.declined, in: .accept))
        #expect(PendingFriendActions.isReflected(.declined, in: .add))
        #expect(!PendingFriendActions.isReflected(.cancelled, in: .pending))
        #expect(PendingFriendActions.isReflected(.cancelled, in: .add))
    }
}
