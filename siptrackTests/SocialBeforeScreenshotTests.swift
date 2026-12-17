//
//  SocialBeforeScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// The Social feed as it is before its rebuild, from its own views: the feed's parts in its
/// order and margins, one post, a post going up, a post that failed, the feed with nothing
/// loaded yet, and the comment sheet. PNGs in `build/screenshots/social/before/`. Only a
/// missing image fails. The stores these views read can't be filled from a test, so the
/// reactions and comments are empty and the comment sheet, with nobody signed in, says
/// the photo is gone: that is what these views draw without an account.
@Suite(.serialized)
@MainActor
struct SocialBeforeScreenshotTests {
    @Test func rendersTheFeedAsItIs() async throws {
        let connected = await SocialShots.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let state = AppState()
        let friends = FriendsStore(appState: state)
        let router = Router()
        let asset = try #require(NightPhotoStore.save(
            SocialShots.photo(.systemPurple, .systemYellow, label: "Tequila"),
            eventId: "shot-night", takenAt: SocialShots.now.addingTimeInterval(-60)))
        defer { NightPhotoStore.delete(id: asset.id) }

        let anaNight = SocialShots.night(startedMinutesAgo: 95, peak: 0.062)
        let friendPost = SocialShots.post("before-ana", by: SocialShots.ana, night: anaNight, minutesAgo: 4,
                                          drink: "Margarita", icon: "wine-outline", number: 3, bac: 0.061)
        let marcoNight = SocialShots.night(startedMinutesAgo: 400, endedMinutesAgo: 130, peak: 0.04)
        let oldPost = SocialShots.post("before-marco", by: SocialShots.marco, night: marcoNight, minutesAgo: 190,
                                       drink: "Beer", icon: "beer-outline", number: 2, bac: 0.032, inset: false,
                                       colors: (.systemGreen, .systemBlue))
        let posting = SocialShots.queued(.uploading, attempts: 1, assetId: asset.id)
        let failed = SocialShots.queued(.failed, attempts: 5, assetId: asset.id)

        func card(_ item: PhotoFeedItem) -> PhotoPostCard {
            PhotoPostCard(item: item, now: SocialShots.now, onOpenThread: {}, onOpenNight: {},
                          onOpenProfile: {}, onDelete: {}, onReport: {}, onBlock: {})
        }

        for text in [DynamicTypeSize.large, .accessibility3] {
            let size = SocialShots.sizeName(text)
            let pages: [(String, AnyView, CGFloat?)] = [
                ("full-feed", AnyView(
                    VStack(alignment: .leading, spacing: 0) {
                        LiveNowRow(items: SocialShots.liveRow, now: SocialShots.now) { _ in }
                            .padding(.bottom, 20)
                        PendingPostCard(post: posting, profile: SocialShots.me, onDelete: {})
                            .padding(.bottom, 28)
                        card(friendPost)
                            .padding(.bottom, 28)
                        card(oldPost)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                ), nil),
                ("one-post", AnyView(card(friendPost).padding(16)), nil),
                ("posting", AnyView(
                    PendingPostCard(post: posting, profile: SocialShots.me, onDelete: {}).padding(16)
                ), nil),
                ("failed", AnyView(
                    VStack(spacing: 28) {
                        PendingPostCard(post: failed, profile: SocialShots.me, onDelete: {})
                        FailedPostsRow(posts: [failed, failed])
                    }
                    .padding(16)
                ), nil),
                ("empty-loading", AnyView(
                    NavigationStack {
                        FeedView(photoFeed: PhotoFeedStore(), isCovered: .constant(false), onAddFriend: {})
                    }
                ), 812),
                ("comments", AnyView(
                    NightThreadSheet(key: friendPost.threadKey, ownerName: SocialShots.ana.username)
                ), 600),
            ]
            for (name, page, height) in pages {
                let screen = page
                    .environmentObject(state)
                    .environmentObject(friends)
                    .environment(router)
                let image = try await SocialShots.render(screen, text: text, height: height, in: scene)
                try SocialShots.save(image, as: "\(name)-\(size).png", in: "before")
            }
        }
    }
}
