//
//  SocialAfterScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// The rebuilt Social feed, from its content views and hand-made data: the full feed, one
/// post, posts on their way, posts that failed, each empty state, the screens before the feed
/// and the comment sheet, at the default text size and at AX3. PNGs in
/// `build/screenshots/social/after/`. Only a missing image fails.
@Suite(.serialized)
@MainActor
struct SocialAfterScreenshotTests {
    /// Photos from the cache the posts were drawn into, and no haptics.
    private static let services = SocialServices(
        cachedPhoto: { source, _ in PostedPhotoCache.shared.image(for: source.postedURL) }
    )

    @Test func rendersTheRebuiltFeed() async throws {
        let connected = await SocialShots.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let asset = try #require(NightPhotoStore.save(
            SocialShots.photo(.systemPurple, .systemYellow, label: "Tequila"),
            eventId: "shot-night", takenAt: SocialShots.now.addingTimeInterval(-60)))
        defer { NightPhotoStore.delete(id: asset.id) }

        let anaNight = SocialShots.night(startedMinutesAgo: 95, peak: 0.062)
        let friendPost = SocialShots.post("after-ana", by: SocialShots.ana, night: anaNight, minutesAgo: 4,
                                          drink: "Margarita", icon: "wine-outline", number: 3, bac: 0.061)
        let marcoNight = SocialShots.night(startedMinutesAgo: 400, endedMinutesAgo: 130, peak: 0.04)
        let oldPost = SocialShots.post("after-marco", by: SocialShots.marco, night: marcoNight, minutesAgo: 190,
                                       drink: "Beer", icon: "beer-outline", number: 2, bac: 0.032, inset: false,
                                       colors: (.systemGreen, .systemBlue))
        let posting = SocialShots.queued(.uploading, attempts: 1, assetId: asset.id)
        let waiting = SocialShots.queued(.waiting, attempts: 2, assetId: asset.id, photoId: "waiting")
        let failed = SocialShots.queued(.failed, attempts: 5, assetId: asset.id)

        let comments = Self.comments(on: friendPost)
        let busy = PostSocial(counts: [.beer: 4, .water: 1], mine: .beer, commentCount: 3, latestComment: comments.last)
        let quiet = PostSocial()
        func card(_ item: PhotoFeedItem, _ social: PostSocial) -> PostCard {
            PostCard(item: item, now: SocialShots.now, social: social, actions: PostActions(openProfile: {}))
        }
        func feed(_ posts: [PhotoFeedItem], footer: SocialFeedFooter, live: [FeedItem] = [],
                  requests: Int = 0, pending: SocialPendingRows = SocialPendingRows()) -> some View {
            SocialFeedContent(now: SocialShots.now, requestCount: requests, liveRow: live, pending: pending,
                              myProfile: SocialShots.me, posts: posts, footer: footer) { item in
                card(item, item.id == friendPost.id ? busy : quiet)
            }
        }
        func sheet(_ rows: [CommentRowModel]) -> some View {
            CommentsSheetContent(title: NightThreadCopy.title(isOwn: false, ownerName: SocialShots.ana.username),
                                 now: SocialShots.now, rows: rows, counts: busy.counts, mine: busy.mine,
                                 reactors: ["diego.r", "sofia_m", "marco"],
                                 emptyMessage: NightThreadCopy.empty(isOwn: false, ownerName: SocialShots.ana.username),
                                 draft: .constant(""), picked: .constant([]))
        }

        for text in [DynamicTypeSize.large, .accessibility3] {
            let size = SocialShots.sizeName(text)
            let tall: CGFloat = text.isAccessibilitySize ? 4200 : 2400
            let pages: [(String, AnyView, CGFloat?)] = [
                ("full-feed", AnyView(feed([friendPost, oldPost], footer: .none, live: SocialShots.liveRow,
                                           requests: 2, pending: SocialPendingRows(cards: [posting]))), tall),
                ("one-post", AnyView(card(friendPost, busy).padding(DSSpacing.m)), nil),
                ("posting", AnyView(
                    VStack(spacing: DSSpacing.xl) {
                        PendingPostCard(post: posting, profile: SocialShots.me, onDelete: {})
                        PendingPostCard(post: waiting, profile: SocialShots.me, onDelete: {})
                    }
                    .padding(DSSpacing.m)
                ), nil),
                ("failed", AnyView(
                    VStack(spacing: DSSpacing.xl) {
                        PendingPostCard(post: failed, profile: SocialShots.me, onDelete: {})
                        FailedPostsRow(posts: [failed, failed], onRetry: {}, onDiscard: {})
                    }
                    .padding(DSSpacing.m)
                ), nil),
                ("empty-no-friends", AnyView(feed([], footer: .noFriends)), 812),
                ("empty-no-photos", AnyView(feed([], footer: .noFriendPhotos, live: SocialShots.liveRow)), 812),
                ("loading", AnyView(feed([], footer: .loading)), 812),
                ("signed-out", AnyView(NavigationStack { SocialSignedOutContent() }), 812),
                ("connecting", AnyView(SocialConnectingContent()), 812),
                ("could-not-connect", AnyView(SocialCouldNotConnectContent {}), 812),
                ("comments", AnyView(sheet(Self.rows(comments))), 700),
                ("comments-empty", AnyView(sheet([])), 700),
            ]
            for (name, page, height) in pages {
                let screen = page.environment(\.socialServices, Self.services)
                let image = try await SocialShots.render(screen, text: text, height: height, in: scene)
                try SocialShots.save(image, as: "\(name)-\(size).png", in: "after")
            }
        }
    }

    /// Three comments on Ana's photo: hers, a friend's mentioning her, and mine still sending.
    private static func comments(on item: PhotoFeedItem) -> [ThreadComment] {
        let ago = { (minutes: Double) in SocialShots.now.addingTimeInterval(-minutes * 60) }
        return [
            ThreadComment(id: "c1", uid: "ana", username: "anapaula", text: "Best margarita in town, no contest",
                          mentions: [], at: ago(3)),
            ThreadComment(id: "c2", uid: "diego", username: "diego.r", text: "@anapaula save me one, on my way",
                          mentions: [ThreadMention(uid: "ana", username: "anapaula")], at: ago(2)),
            ThreadComment(id: "c3", uid: "me", username: "lorenzo", text: "Pace yourselves 💧",
                          mentions: [], at: ago(0), isPending: true),
        ]
    }

    private static func rows(_ comments: [ThreadComment]) -> [CommentRowModel] {
        let people = [SocialShots.ana, SocialShots.diego, SocialShots.me]
        return comments.map { comment in
            let author = people.first { $0.uid == comment.uid } ?? SocialShots.me
            return CommentRowModel(id: comment.id, comment: comment, name: comment.username, author: author,
                                   isOwner: comment.uid == "ana", canDelete: comment.uid == "me" && !comment.isPending,
                                   canReport: comment.uid != "me")
        }
    }
}
