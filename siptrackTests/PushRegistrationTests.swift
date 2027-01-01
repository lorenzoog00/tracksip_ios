//
//  PushRegistrationTests.swift
//  siptrackTests
//

import Testing
import Foundation
import UserNotifications
@testable import siptrack

@MainActor
struct PushRegistrationTests {
    @Test func doesNotAskWithoutAnyRequest() {
        #expect(!PushRegistration.shouldAsk(sentCount: 0, incomingCount: 0, status: .notDetermined))
    }

    @Test func asksAfterSending() {
        #expect(PushRegistration.shouldAsk(sentCount: 1, incomingCount: 0, status: .notDetermined))
    }

    @Test func asksWhenARequestArrives() {
        #expect(PushRegistration.shouldAsk(sentCount: 0, incomingCount: 2, status: .notDetermined))
    }

    @Test func neverAsksOnceDecided() {
        #expect(!PushRegistration.shouldAsk(sentCount: 1, incomingCount: 1, status: .authorized))
        #expect(!PushRegistration.shouldAsk(sentCount: 1, incomingCount: 1, status: .denied))
    }

    @Test func tokenIsLowercaseHex() {
        let token = PushRegistration.hexString(Data([0x00, 0xAB, 0x0F, 0xFF]))
        #expect(token == "00ab0fff")
    }

    // MARK: - Activity pushes

    /// A photo push as the server sends it, with `extra` on top.
    private func photoPush(_ extra: [AnyHashable: Any] = [:]) -> PushRoute {
        var info: [AnyHashable: Any] = ["route": "thread", "owner": "A", "started_at": 1700000000000, "photo_id": "p1"]
        info.merge(extra) { _, new in new }
        return PushRoute(userInfo: info)
    }

    @Test func activityPushesCarryTheirRowAndComment() {
        #expect(photoPush(["item": "c_c1", "comment_id": "c1"])
            == .thread(owner: "A", startedAt: 1700000000000, photoId: "p1", commentId: "c1", itemId: "c_c1"))
        // A reaction row's push names no comment.
        #expect(photoPush(["item": "r_A_1700000000000_p1"])
            == .thread(owner: "A", startedAt: 1700000000000, photoId: "p1", commentId: nil,
                       itemId: "r_A_1700000000000_p1"))
        // From a server that doesn't send them yet, the photo opens all the same.
        #expect(photoPush() == .thread(owner: "A", startedAt: 1700000000000, photoId: "p1"))
    }

    @Test func requestAndAcceptedPushesOpenTheBellAndTheProfile() {
        #expect(PushRoute(userInfo: ["route": "friends", "kind": "request", "username": "Ana_9"])
            == .friendRequest(username: "ana_9"))
        #expect(PushRoute(userInfo: ["route": "friends", "kind": "accepted", "username": "ana_9", "item": "a_B"])
            == .friendAccepted(username: "ana_9", itemId: "a_B"))
        #expect(PushRoute(userInfo: ["route": "friends", "kind": "accepted", "username": "ana_9"])
            == .friendAccepted(username: "ana_9", itemId: nil))
    }

    @Test func aFriendsNightPushOpensThatNight() {
        let night: [AnyHashable: Any] = ["route": "night", "username": "Ana_9", "owner": "A",
                                         "started_at": 1700000000000, "item": "n_A_1700000000000"]
        #expect(PushRoute(userInfo: night)
            == .friendNight(username: "ana_9", owner: "A", startedAt: 1700000000000, itemId: "n_A_1700000000000"))
        // Without what finds the night: Social, as an older push.
        for missing in ["username", "owner", "started_at"] {
            var partial = night
            partial[missing] = nil
            #expect(PushRoute(userInfo: partial) == .social)
        }
        #expect(PushRoute(userInfo: night.merging(["owner": "a/b"]) { $1 }) == .social)
    }

    @Test func malformedActivityFieldsFallBackToTodaysRoutes() {
        // A bad row id or comment id is dropped; the photo still opens.
        #expect(photoPush(["item": "../x", "comment_id": "c1"])
            == .thread(owner: "A", startedAt: 1700000000000, photoId: "p1", commentId: "c1", itemId: nil))
        #expect(photoPush(["item": "c_c1", "comment_id": "a/b"])
            == .thread(owner: "A", startedAt: 1700000000000, photoId: "p1", commentId: nil, itemId: "c_c1"))
        #expect(photoPush(["item": 7, "comment_id": ""])
            == .thread(owner: "A", startedAt: 1700000000000, photoId: "p1"))
        // Up to 64 letters and digits for a comment id, 200 for a row id.
        let comment64 = String(repeating: "a", count: 64)
        let item200 = "c_" + String(repeating: "b", count: 198)
        #expect(photoPush(["item": item200, "comment_id": comment64])
            == .thread(owner: "A", startedAt: 1700000000000, photoId: "p1", commentId: comment64, itemId: item200))
        #expect(photoPush(["item": item200 + "b", "comment_id": comment64 + "a"])
            == .thread(owner: "A", startedAt: 1700000000000, photoId: "p1"))
        // An acceptance with a bad row id still opens the profile.
        #expect(PushRoute(userInfo: ["route": "friends", "kind": "accepted", "username": "ana_9", "item": "../x"])
            == .friendAccepted(username: "ana_9", itemId: nil))
        // An unknown kind, a bad or missing name, or no kind at all: My friends, as in 1.0.26.
        #expect(PushRoute(userInfo: ["route": "friends", "kind": "party", "username": "ana_9"]) == .friends)
        #expect(PushRoute(userInfo: ["route": "friends", "kind": "request", "username": "no way!"]) == .friends)
        #expect(PushRoute(userInfo: ["route": "friends", "kind": "accepted"]) == .friends)
        #expect(PushRoute(userInfo: ["route": "friends", "username": "ana_9"]) == .friends)
    }
}
