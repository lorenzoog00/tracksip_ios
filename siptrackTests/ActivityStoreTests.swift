//
//  ActivityStoreTests.swift
//  siptrackTests
//

import Foundation
import Testing
@testable import siptrack

/// `ActivityStore` over a fake backend: what the bell counts as the inbox doc and its rows
/// answer, and when `seen_at` is written.
@MainActor
struct ActivityStoreTests {
    private let service = FakeActivityService()
    private let friendsService = FakeFriendsService()
    private let state = TestApp().state
    private let seenAt = Date().addingTimeInterval(-3600)

    private func signedIn() -> ActivityStore {
        let friends = FriendsStore(links: state.friendsLinks, service: friendsService, social: FakeSocialService())
        let store = ActivityStore(friends: friends, service: service)
        friendsService.account.signIn("me")
        service.account.signIn("me")
        return store
    }

    /// Someone accepted my request `minutes` after the bell was last opened.
    private func accepted(_ from: String, minutes: Double, opened: Bool = false) -> ActivityItem {
        ActivityItem(id: "a_\(from)", kind: .accepted, at: seenAt.addingTimeInterval(minutes * 60),
                     opened: opened, from: from, fromName: from)
    }

    @Test func nothingCountsUntilTheInboxAndItsRowsHaveAnswered() async {
        let store = signedIn()
        service.itemsWatch?(.value([accepted("ana", minutes: 5)]))
        await settle()
        #expect(store.unseenCount == 0)
        #expect(store.rows.isEmpty)

        service.seenAtWatch?(.value(seenAt))
        await settle { store.unseenCount == 1 }
        #expect(store.unseenCount == 1)
        #expect(store.rows.count == 1)
    }

    @Test func onlyUnopenedRowsSinceTheBellWasOpenedCount() async {
        let store = signedIn()
        service.seenAtWatch?(.value(seenAt))
        service.itemsWatch?(.value([
            accepted("ana", minutes: 5), accepted("ben", minutes: -5), accepted("cy", minutes: 10, opened: true)
        ]))
        await settle { store.rows.count == 3 }

        #expect(store.rows.count == 3)
        #expect(store.unseenCount == 1)
    }

    @Test func anOpenedRowStopsCountingAtOnce() async {
        let store = signedIn()
        service.seenAtWatch?(.value(seenAt))
        service.itemsWatch?(.value([accepted("ana", minutes: 5)]))
        await settle { store.unseenCount == 1 }

        store.markOpened("a_ana")
        #expect(store.unseenCount == 0)
        #expect(service.opened == ["a_ana"])
    }

    @Test func openingAndClosingTheListWritesSeen() async {
        let store = signedIn()
        service.seenAtWatch?(.value(seenAt))
        service.itemsWatch?(.value([accepted("ana", minutes: 5)]))
        await settle { store.unseenCount == 1 }

        store.beginViewing()
        #expect(service.seenWrites == 1)
        #expect(store.unseenCount == 0)
        #expect(store.newIds == ["a_ana"])

        store.endViewing()
        #expect(service.seenWrites == 2)
        #expect(store.newIds.isEmpty)
    }

    @Test func seenIsNeverWrittenBeforeTheInboxIsRead() async {
        let store = signedIn()
        store.beginViewing()
        store.endViewing()
        #expect(service.seenWrites == 0)
    }

    @Test func aFailedListenerShowsNothingAndStops() async {
        let store = signedIn()
        service.seenAtWatch?(.value(seenAt))
        service.itemsWatch?(.ended)
        await settle { service.itemsWatch == nil }

        #expect(service.itemsWatch == nil)
        #expect(store.rows.isEmpty)
        #expect(store.unseenCount == 0)
    }

    @Test func signingOutStopsTheListenersAndClearsTheCount() async {
        let store = signedIn()
        service.seenAtWatch?(.value(seenAt))
        service.itemsWatch?(.value([accepted("ana", minutes: 5)]))
        await settle { store.unseenCount == 1 }

        service.account.signIn(nil)
        #expect(service.seenAtWatch == nil)
        #expect(service.itemsWatch == nil)
        #expect(store.unseenCount == 0)
        #expect(store.rows.isEmpty)
    }
}
