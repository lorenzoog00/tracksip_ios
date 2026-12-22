//
//  FriendsStoreTests.swift
//  siptrackTests
//

import Foundation
import Testing
@testable import siptrack

/// `FriendsStore` over a fake backend: what the rows say as the listeners and the friend
/// actions answer, when a friend's night shows, and that sign-out stops every listener.
@MainActor
struct FriendsStoreTests {
    private let service = FakeFriendsService()
    private let state = TestApp().state
    private let ana = FriendsSamples.profile("ana")

    private func signedIn() -> FriendsStore {
        let store = FriendsStore(links: state.friendsLinks, service: service, social: FakeSocialService())
        service.account.signIn("me")
        return store
    }

    private func night(endedAt: Date? = nil, expiresIn seconds: TimeInterval = 3600) -> SharedNight {
        let start = SharedNight.wholeSecond(Date().addingTimeInterval(-600))
        return SharedNight(startedAt: start, endedAt: endedAt, lastDrinkAt: start,
                           expiresAt: Date().addingTimeInterval(seconds), samples: [0], drinks: [])
    }

    @Test func signingInStartsTheListenersAndSigningOutStopsThem() async {
        let store = signedIn()
        #expect(service.open == ["profile", "friends", "incoming", "outgoing", "blocked", "night:me", "ended:me"])
        #expect(store.currentUid == "me")

        service.deliver([ana.uid], to: "friends")
        await settle { service.open.contains("night:\(ana.uid)") }
        #expect(service.open.isSuperset(of: ["night:\(ana.uid)", "ended:\(ana.uid)"]))

        service.account.signIn(nil)
        #expect(service.open.isEmpty)
        #expect(store.currentUid == nil)
    }

    @Test func rowsSayWhereIStandFromTheListeners() async {
        let store = signedIn()
        service.deliver(["a"], to: "friends")
        service.deliver([IncomingFriendRequest(from: "b", sentAt: nil)], to: "incoming")
        service.deliver(["c"], to: "outgoing")
        await settle { store.rowState(for: "c") == .pending }

        #expect(store.rowState(for: "a") == .friend)
        #expect(store.rowState(for: "b") == .accept)
        #expect(store.rowState(for: "c") == .pending)
        #expect(store.rowState(for: "d") == .add)
    }

    @Test func aCancelledRequestShowsAtOnceAndEndsWhenTheListenerAgrees() async throws {
        let store = signedIn()
        service.deliver(["c"], to: "outgoing")
        await settle { store.rowState(for: "c") == .pending }

        try await store.cancelRequest(to: "c")
        #expect(service.calls == ["cancelRequest c"])
        #expect(store.rowState(for: "c") == .add)
        #expect(store.pending.isPending("c"))

        service.deliver([String](), to: "outgoing")
        await settle { !store.pending.isPending("c") }
        #expect(!store.pending.isPending("c"))
        #expect(store.rowState(for: "c") == .add)
    }

    @Test func aFailedAnswerPutsTheRowBack() async {
        let store = signedIn()
        service.deliver([IncomingFriendRequest(from: "b", sentAt: nil)], to: "incoming")
        await settle { store.rowState(for: "b") == .accept }
        service.callError = FriendsTestError()

        await #expect(throws: FriendsTestError.self) { try await store.respond(to: "b", accept: true) }
        #expect(service.calls == ["accept b"])
        #expect(store.rowState(for: "b") == .accept)
        #expect(!store.pending.isPending("b"))
    }

    @Test func aFriendsNightShowsOnceBothOfTheirListenersAnswer() async {
        let store = signedIn()
        service.profiles[ana.uid] = ana
        service.deliver([ana.uid], to: "friends")
        await settle { service.open.contains("ended:\(ana.uid)") }
        #expect(!store.nightsKnown)

        let live = night()
        service.deliver(ListenerUpdate<SharedNight?>.value(live), to: "night:\(ana.uid)")
        service.deliver(ListenerUpdate<[SharedNight]>.value([]), to: "ended:\(ana.uid)")
        await settle { store.nightsKnown && !store.feed.isEmpty }

        #expect(store.nightsKnown)
        #expect(store.feed.map(\.night) == [live])
        #expect(store.liveCount == 1)
    }

    @Test func anEndedNightListenerShowsNothingAndStops() async {
        let store = signedIn()
        service.profiles[ana.uid] = ana
        service.deliver([ana.uid], to: "friends")
        await settle { service.open.contains("ended:\(ana.uid)") }

        service.deliver(ListenerUpdate<SharedNight?>.ended, to: "night:\(ana.uid)")
        service.deliver(ListenerUpdate<[SharedNight]>.value([]), to: "ended:\(ana.uid)")
        await settle { store.nightsKnown }

        #expect(store.nightsKnown)
        #expect(store.feed.isEmpty)
        // Dead until its back-off, or the app coming back to the front, tries it again.
        #expect(!service.open.contains("night:\(ana.uid)"))
    }

    @Test func expiredAndOpenEndedCopiesAreLeftOut() async {
        let store = signedIn()
        service.profiles[ana.uid] = ana
        service.deliver([ana.uid], to: "friends")
        await settle { service.open.contains("ended:\(ana.uid)") }

        let shown = night(endedAt: Date().addingTimeInterval(-60))
        let expired = night(endedAt: Date().addingTimeInterval(-60), expiresIn: -1)
        let open = night()
        service.deliver(ListenerUpdate<SharedNight?>.value(nil), to: "night:\(ana.uid)")
        service.deliver(ListenerUpdate<[SharedNight]>.value([shown, expired, open]), to: "ended:\(ana.uid)")
        await settle { !store.feed.isEmpty }

        #expect(store.feed.map(\.night) == [shown])
    }

    @Test func searchFindsPeopleThroughTheSocialService() async throws {
        let social = FakeSocialService()
        social.searchResults["an"] = [ana]
        let store = FriendsStore(links: state.friendsLinks, service: service, social: social)

        #expect(try await store.search("an").map(\.username) == ["ana"])
    }

    @Test func requestsReadTheirSenderAndWhenTheyWereSent() {
        let sent = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(IncomingFriendRequest.parse(["from": "b", "created_at": 1_700_000_000_000.0])
                == IncomingFriendRequest(from: "b", sentAt: sent))
        #expect(IncomingFriendRequest.parse(["from": "b", "created_at": sent])?.sentAt == sent)
        #expect(IncomingFriendRequest.parse(["from": "b", "created_at": "yesterday"])
                == IncomingFriendRequest(from: "b", sentAt: nil))
        #expect(IncomingFriendRequest.parse(["created_at": sent]) == nil)
    }
}
