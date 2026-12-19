import SwiftUI
import Testing
@testable import siptrack

/// Comments over the feed, BeReal's way: the newest lines under a post with "View all N
/// comments", and the sheet that opens over the feed (empty, a few, a long thread, typing), at
/// the default text size and at AX3, into `social-comments/after/`. With the rules behind the
/// lines and behind a comment shown before the server has it.
@Suite(.serialized)
@MainActor
struct SocialCommentsScreenshotTests {
    private static let now = SocialShots.now
    private static let people = [SocialShots.ana, SocialShots.diego, SocialShots.sofia, SocialShots.marco, SocialShots.me]
    private static let words = ["Best margarita in town, no contest", "@anapaula save me one, on my way",
                                "Who's driving tonight?", "Uber, always 🚕", "Pace yourselves 💧",
                                "This place closes at 2 btw", "Last round then tacos 🌮"]

    private static func comment(_ index: Int, minutesAgo: Double, pending: Bool = false) -> ThreadComment {
        let person = people[index % people.count]
        return ThreadComment(id: "c\(index)", uid: person.uid, username: person.username,
                             text: words[index % words.count], mentions: [],
                             at: now.addingTimeInterval(-minutesAgo * 60), isPending: pending)
    }

    private static func thread(_ count: Int) -> [ThreadComment] {
        (0..<count).map { comment($0, minutesAgo: Double(count - $0) * 4) }
    }

    @Test func rendersEveryState() async throws {
        let night = SocialShots.night(startedMinutesAgo: 95, peak: 0.062)
        let post = SocialShots.post("comments-ana", by: SocialShots.ana, night: night, minutesAgo: 4,
                                    drink: "Margarita", icon: "wine-outline", number: 3, bac: 0.061)
        let many = Self.thread(12)
        func card(_ preview: CommentPreview, count: Int) -> AnyView {
            AnyView(PostCard(item: post, now: Self.now,
                             social: PostSocial(counts: [.beer: 4], mine: .beer, commentCount: count, preview: preview),
                             actions: PostActions(openProfile: {}))
                .padding(DSSpacing.m)
                .environment(\.socialServices, SocialServices(cachedPhoto: { source, _ in SocialShots.photos[source.postedURL] })))
        }
        try await ScreenshotRig.shoot([
            ("feed-preview", card(CommentPreview.make(latest: Array(many.suffix(3)), sending: [], blocked: [], count: 12), count: 12)),
            ("feed-preview-one", card(CommentPreview.make(latest: [Self.comment(0, minutesAgo: 2)], sending: [], blocked: [], count: 1), count: 1)),
        ], into: "social-comments/after")

        func sheet(_ comments: [ThreadComment], draft: String = "", picked: [String] = []) -> AnyView {
            let rows = comments.map { comment in
                CommentRowModel(id: comment.id, comment: comment, name: comment.username,
                                author: Self.people.first { $0.uid == comment.uid } ?? SocialShots.me,
                                isOwner: comment.uid == SocialShots.ana.uid,
                                canDelete: comment.uid == SocialShots.me.uid && !comment.isPending,
                                canReport: comment.uid != SocialShots.me.uid)
            }
            return AnyView(CommentsSheetContent(
                title: NightThreadCopy.title(isOwn: false, ownerName: SocialShots.ana.username), now: Self.now,
                rows: rows, counts: [.beer: 4, .water: 1], mine: .beer, reactors: ["diego.r", "sofia_m"],
                emptyMessage: NightThreadCopy.empty(isOwn: false, ownerName: SocialShots.ana.username),
                draft: .constant(draft), picked: .constant(picked),
                profile: { name in Self.people.first { $0.username == name }
                    ?? FriendProfile(uid: name, username: name, photoURL: nil, avatarColor: "") }))
        }
        let few = Array(many.prefix(3)) + [Self.comment(4, minutesAgo: 0, pending: true)]
        try await ScreenshotRig.shoot([
            ("sheet-empty", sheet([])),
            ("sheet-few", sheet(few)),
            ("sheet-long", sheet(many)),
            ("sheet-composing", sheet(few, draft: "@anapaula save me a seat, 5 min", picked: ["anapaula"])),
        ], into: "social-comments/after") { view, text, scene in
            try await ScreenshotRig.draw(view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                                         height: ScreenshotRig.phoneHeight, in: scene)
        }
    }

    // MARK: - The lines under a post

    @Test func theCardShowsTheNewestTwoAndCountsTheRest() {
        let preview = CommentPreview.make(latest: Array(Self.thread(5).suffix(3)), sending: [], blocked: [], count: 5)
        #expect(preview.lines.map(\.id) == ["c3", "c4"])
        #expect(preview.viewAll == "View all 5 comments")
        let both = CommentPreview.make(latest: Self.thread(2), sending: [], blocked: [], count: 2)
        #expect(both.lines.count == 2 && both.viewAll == nil)
        #expect(CommentPreview.make(latest: [], sending: [], blocked: [], count: 0) == CommentPreview())
    }

    @Test func blockedPeopleLeaveTheLinesAndAnUnknownCountHasNoNumber() {
        let comments = Self.thread(3)
        let preview = CommentPreview.make(latest: comments, sending: [], blocked: [comments[2].uid], count: nil)
        #expect(preview.lines.map(\.id) == ["c0", "c1"])
        #expect(preview.viewAll == "View all comments")
    }

    @Test func myCommentShowsWhileSendingAndOnlyOnceWhenTheServerHasIt() {
        let thread = Self.thread(2)
        let sending = CommentSend.pending("On my way", uid: "me", username: "lorenzo", at: Self.now)
        let early = CommentPreview.make(latest: thread, sending: [sending], blocked: [], count: 2)
        #expect(early.lines.last == sending)
        #expect(early.viewAll == "View all 3 comments")
        var copy = sending
        copy.id = "server-1"
        copy.isPending = false
        let landed = CommentPreview.make(latest: thread + [copy], sending: [sending], blocked: [], count: 3)
        #expect(landed.lines.map(\.id) == ["c1", "server-1"])
        #expect(landed.viewAll == "View all 3 comments")
        // The same words again later are a new comment, shown while they send.
        var again = sending
        again.id = "pending-again"
        again.at = Self.now.addingTimeInterval(600)
        #expect(CommentPreview.make(latest: thread + [copy], sending: [again], blocked: [], count: 3).lines.last == again)
    }

    // MARK: - Sending

    @Test func aSentCommentTakesThePendingOnesPlaceAndAFailedOneGoes() {
        let thread = Self.thread(2)
        let sending = CommentSend.pending("On my way", uid: "me", username: "lorenzo", at: Self.now)
        #expect(sending.isPending && sending.id.hasPrefix("pending-"))
        var sent = sending
        sent.id = "server-1"
        sent.isPending = false
        #expect(CommentSend.confirm(sent, pendingId: sending.id, in: thread + [sending]) == thread + [sent])
        // A refresh brought the server's copy first: only the pending one goes.
        #expect(CommentSend.confirm(sent, pendingId: sending.id, in: thread + [sent, sending]) == thread + [sent])
        #expect(CommentSend.rollBack(sending.id, in: thread + [sending]) == thread)
        #expect(CommentSend.rollBack(sending.id, in: thread) == thread)
    }
}
