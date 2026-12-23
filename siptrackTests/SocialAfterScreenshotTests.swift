//
//  SocialAfterScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// The rebuilt Social feed in direction A ("now"), from its content views and hand-made data:
/// the full feed (out tonight, "leo is out too", a ¡Salud! row), a feed with an ended night's photos on one
/// card (its first page and its second), one post, the top bar (wordmark, night pill, bell), the stamp's four states (with BAC, without, first drink, drink 9), the ¡Salud!
/// moment, posts on their way, posts that failed, each
/// empty state, the screens before the feed and the comment sheet, at the default text size
/// and at AX3. PNGs in `build/screenshots/social/after/`. Only a missing image fails.
@Suite(.serialized)
@MainActor
struct SocialAfterScreenshotTests {
    /// The photos the posts were drawn with, and no haptics.
    private static let services = SocialServices(
        cachedPhoto: { source, _ in SocialShots.photos[source.postedURL] }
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
        // Ana's night's earlier photos: her night is live, so each is a card of its own.
        let anaEarlier = [
            SocialShots.post("after-ana-2", by: SocialShots.ana, night: anaNight, minutesAgo: 35,
                             drink: "Beer", icon: "beer-outline", number: 2, bac: 0.04, colors: (.systemRed, .systemYellow)),
            SocialShots.post("after-ana-1", by: SocialShots.ana, night: anaNight, minutesAgo: 70,
                             drink: "Beer", icon: "beer-outline", number: 1, bac: 0.02, colors: (.systemTeal, .systemBlue)),
            SocialShots.post("after-ana-0", by: SocialShots.ana, night: anaNight, minutesAgo: 80,
                             drink: "Water", icon: "water-outline", number: 1, bac: 0.01, colors: (.systemMint, .systemGray)),
        ]
        // Mine a minute after Ana's: a ¡Salud!.
        let myNight = SocialShots.night(startedMinutesAgo: 60, peak: 0.03)
        let myPost = SocialShots.post("after-me", by: SocialShots.me, night: myNight, minutesAgo: 3,
                                      drink: "Mezcal", icon: "wine-outline", number: 2, bac: nil,
                                      colors: (.systemPink, .systemPurple), isMine: true)
        let allPosts = [myPost, friendPost] + anaEarlier + [oldPost]
        // Sofía's night ended 45 minutes ago: her three photos on one card, from the first.
        let sofiaEnded = SocialShots.night(startedMinutesAgo: 330, endedMinutesAgo: 45, peak: 0.13)
        let sofiaPhotos = [
            SocialShots.post("ended-sofia-3", by: SocialShots.sofia, night: sofiaEnded, minutesAgo: 90,
                             drink: "Tequila", icon: "flask-outline", number: 7, bac: 0.124, colors: (.systemPink, .systemOrange)),
            SocialShots.post("ended-sofia-2", by: SocialShots.sofia, night: sofiaEnded, minutesAgo: 200,
                             drink: "Margarita", icon: "wine-outline", number: 4, bac: 0.071, colors: (.systemPurple, .systemBlue)),
            SocialShots.post("ended-sofia-1", by: SocialShots.sofia, night: sofiaEnded, minutesAgo: 300,
                             drink: "Beer", icon: "beer-outline", number: 1, bac: 0.018, colors: (.systemYellow, .systemGreen)),
        ]
        let sofiaPages = Array(sofiaPhotos.reversed())
        // The stamp row's states: with BAC (Ana's post), without, the first drink, drink 9.
        let sofiaNight = SocialShots.night(startedMinutesAgo: 80, peak: 0.03)
        let noBAC = SocialShots.post("stamp-no-bac", by: SocialShots.sofia, night: sofiaNight, minutesAgo: 0,
                                     drink: "Beer", icon: "beer-outline", number: 4, bac: nil,
                                     colors: (.systemOrange, .systemBrown))
        let diegoNight = SocialShots.night(startedMinutesAgo: 25, peak: 0.01)
        let firstDrink = SocialShots.post("stamp-first", by: SocialShots.diego, night: diegoNight, minutesAgo: 5,
                                          drink: "Aperol Spritz", icon: "sunny", number: 1, bac: 0.012,
                                          colors: (.systemYellow, .systemRed))
        let longNight = SocialShots.night(startedMinutesAgo: 275, peak: 0.09)
        let ninth = SocialShots.post("stamp-ninth", by: SocialShots.marco, night: longNight, minutesAgo: 5,
                                     drink: "Mezcal", icon: "flask-outline", number: 9, bac: 0.094,
                                     colors: (.systemIndigo, .systemPink))
        let pair = try #require(Cheers.pairs(in: allPosts).first)
        let posting = SocialShots.queued(.uploading, attempts: 1, assetId: asset.id)
        let waiting = SocialShots.queued(.waiting, attempts: 2, assetId: asset.id, photoId: "waiting")
        let failed = SocialShots.queued(.failed, attempts: 5, assetId: asset.id)

        let comments = Self.comments(on: friendPost)
        let busy = PostSocial(counts: [.beer: 4, .water: 1], mine: .beer, commentCount: 3,
                              preview: CommentPreview.make(latest: comments, sending: [], blocked: [], count: 3))
        let quiet = PostSocial()
        // An ended night's photos are one card: `page` of them on show, with the dots under it.
        func card(_ item: PhotoFeedItem, _ social: PostSocial, pages: [PhotoFeedItem] = [], page: Int = 0) -> PostCard {
            guard pages.count > 1 else {
                return PostCard(item: item, now: SocialShots.now, social: social, actions: PostActions(openProfile: {}))
            }
            let shown = min(page, pages.count - 1)
            return PostCard(item: pages[shown], now: SocialShots.now, social: social, actions: PostActions(openProfile: {}),
                            pager: PhotoPager(posts: pages.map(\.post), index: shown, select: { _ in }))
        }
        func feed(_ posts: [PhotoFeedItem], footer: SocialFeedFooter, live: [FeedItem] = [],
                  requests: Int = 0, pending: SocialPendingRows = SocialPendingRows(),
                  outToo: FriendProfile? = nil, scrolls: Bool = true) -> some View {
            let cards = FeedCards.cards(posts, now: SocialShots.now)
            let pages = Dictionary(cards.map { ($0.id, $0.pages) }, uniquingKeysWith: { first, _ in first })
            return SocialFeedContent(now: SocialShots.now, requestCount: requests, liveRow: live, pending: pending,
                                     myProfile: SocialShots.me, outToo: outToo, posts: cards.map(\.lead),
                                     cheers: Cheers.pairs(in: posts), cheersRow: FeedCards.cardIds(cards),
                                     footer: footer, scrolls: scrolls) { item in
                card(item, item.id == friendPost.id ? busy : quiet, pages: pages[item.id] ?? [])
            }
        }
        // The top bar with stand-ins of the pill's and the bell's sizes: the real ones read the
        // live night and the activity store.
        func topBar(night: Bool) -> some View {
            SocialTopBar { _ in
                if night {
                    HStack(spacing: DSSpacing.xs) {
                        LiveDot()
                        Text(verbatim: "0.030% · 3m").dsText(.footnote, weight: .semibold)
                    }
                    .padding(.horizontal, DSSpacing.s)
                    .frame(minHeight: DSSize.pill)
                    .background(DSColor.surface, in: Capsule())
                }
            } bell: {
                DSIconButton(systemName: "bell", label: "Activity") {}
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        // The feed scrolled a little under the bar, my live post first, as on the owner's phone
        // with 1.0.32: the bar must hide what passes under it.
        // With `scrolled` false, the feed at its top: my live post's header whole under the bar.
        func overFeed(scrolled: Bool = true) -> some View {
            feed([myPost, friendPost], footer: .none, scrolls: false)
                .offset(y: scrolled ? -DSSpacing.xl * 2 : .zero)
                .frame(maxHeight: .infinity, alignment: .top)
                .safeAreaInset(edge: .top, spacing: 0) { topBar(night: true) }
        }
        func sheet(_ rows: [CommentRowModel]) -> some View {
            CommentsSheetContent(title: NightThreadCopy.title(isOwn: false, ownerName: SocialShots.ana.username),
                                 now: SocialShots.now, rows: rows, counts: busy.counts, mine: busy.mine,
                                 reactors: ["diego.r", "sofia_m", "marco"],
                                 emptyMessage: NightThreadCopy.empty(isOwn: false, ownerName: SocialShots.ana.username),
                                 draft: .constant(""), picked: .constant([]),
                                 profile: { name in
                                     [SocialShots.ana, SocialShots.diego, SocialShots.sofia, SocialShots.marco]
                                         .first { $0.username == name }
                                         ?? FriendProfile(uid: name, username: name, photoURL: nil, avatarColor: "")
                                 })
        }

        // The stamp at each level: its pill and tint, Sober to Danger.
        let levels = VStack(spacing: DSSpacing.m) {
            ForEach([0.01, 0.04, 0.06, 0.11, 0.19, 0.29, 0.36], id: \.self) { bac in
                PostStamp(row: PostStampRow(drinkName: "Margarita", drinkIcon: "wine-outline", drinkNumber: 4,
                                            takenAt: SocialShots.now, out: 124 * 60, bac: bac))
            }
        }
        for text in [DynamicTypeSize.large, .accessibility3] {
            let size = SocialShots.sizeName(text)
            let pages: [(String, AnyView, CGFloat?)] = [
                ("full-feed", AnyView(feed(allPosts, footer: .none, live: SocialShots.liveRow,
                                           requests: 2, pending: SocialPendingRows(cards: [posting]),
                                           outToo: SocialShots.diego, scrolls: false)), nil),
                ("mixed-feed", AnyView(feed([myPost, friendPost] + sofiaPhotos + [oldPost], footer: .none,
                                            scrolls: false)), nil),
                ("ended-night-page-1", AnyView(card(sofiaPages[2], busy, pages: sofiaPages).padding(DSSpacing.m)), nil),
                ("ended-night-page-2", AnyView(card(sofiaPages[2], quiet, pages: sofiaPages, page: 1)
                    .padding(DSSpacing.m)), nil),
                ("top-bar", AnyView(VStack(spacing: DSSpacing.l) { topBar(night: true); topBar(night: false) }), nil),
                ("top-bar-over-feed", AnyView(overFeed()), 812),
                ("top-bar-feed-top", AnyView(overFeed(scrolled: false)), 812),
                // The first post whole between the top bar and the tab bar (its height stands in).
                ("fits-screen", AnyView(feed([friendPost, myPost], footer: .none)
                    .safeAreaInset(edge: .top, spacing: 0) { topBar(night: true) }
                    .safeAreaInset(edge: .bottom, spacing: 0) { Color.red.opacity(0.4).frame(height: 96) }), 852),
                ("stamp-levels", AnyView(levels.padding(DSSpacing.m)), nil),
                ("cheers", AnyView(CheersScreen(pair: pair, onCheers: {}, onContinue: {})), 812),
                ("cheers-done", AnyView(CheersScreen(pair: pair, cheered: true, onCheers: {}, onContinue: {})), 812),
                ("one-post", AnyView(card(friendPost, busy).padding(DSSpacing.m)), nil),
                ("stamp-bac", AnyView(card(friendPost, quiet).padding(DSSpacing.m)), nil),
                ("stamp-no-bac", AnyView(card(noBAC, quiet).padding(DSSpacing.m)), nil),
                ("stamp-first-drink", AnyView(card(firstDrink, quiet).padding(DSSpacing.m)), nil),
                ("stamp-drink-9", AnyView(card(ninth, quiet).padding(DSSpacing.m)), nil),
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
