//
//  PhotoPostsTests.swift
//  siptrackTests
//

import Testing
import Foundation
@testable import siptrack

@MainActor
struct PhotoPostsTests {
    // MARK: - Thread keys

    @Test func nightKeyIdWithoutPhoto() {
        #expect(NightKey(owner: "u", startedAt: 123).id == "u_123")
    }

    @Test func nightKeyIdWithPhoto() {
        #expect(NightKey(owner: "u", startedAt: 123, photoId: "abc").id == "u_123_abc")
    }

    @Test func photoKeysAreDistinctFromTheNightKey() {
        let night = NightKey(owner: "u", startedAt: 123)
        let photo = NightKey(owner: "u", startedAt: 123, photoId: "abc")
        #expect(night != photo)
        #expect(Set([night, photo]).count == 2)
    }

    // MARK: - Push routes

    private func thread(photoId: Any?) -> PushRoute {
        var info: [AnyHashable: Any] = ["route": "thread", "owner": "u", "started_at": 123]
        if let photoId { info["photo_id"] = photoId }
        return PushRoute(userInfo: info)
    }

    @Test func pushRouteParsesPhotoId() {
        #expect(thread(photoId: "abc") == .thread(owner: "u", startedAt: 123, photoId: "abc"))
    }

    @Test func pushRouteWithoutPhotoId() {
        #expect(thread(photoId: nil) == .thread(owner: "u", startedAt: 123, photoId: nil))
    }

    @Test func pushRouteRejectsBadPhotoId() {
        for bad in ["a/b", "a_b", "", "a b", 7] as [Any] {
            #expect(thread(photoId: bad) == .thread(owner: "u", startedAt: 123, photoId: nil))
        }
    }

    @Test func photosPushFeatureIsRegistered() {
        #expect(FirebaseManager.pushFeatures.contains("photos"))
    }
}
