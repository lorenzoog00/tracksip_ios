import SwiftUI

/// A post's reactions and comments as they stand.
struct PostSocial: Equatable {
    var counts: [Reaction: Int] = [:]
    var mine: Reaction? = nil
    /// nil when some may be from people I blocked: no number then (the sheet has it).
    var commentCount: Int? = 0
    /// The newest comment from someone I haven't blocked.
    var latestComment: ThreadComment? = nil
}

/// What a post's card asks of the screen it is on.
struct PostActions {
    var openThread: () -> Void = {}
    /// The poster's night, from "Live".
    var openNight: () -> Void = {}
    /// nil on my own posts: there is no profile of mine to open from here.
    var openProfile: (() -> Void)? = nil
    /// Mine: "Delete photo", which the screen confirms.
    var delete: () -> Void = {}
    /// A friend's: "Report photo" and "Block @user".
    var report: () -> Void = {}
    var block: () -> Void = {}
    /// The same reaction again takes it back.
    var react: (Reaction) -> Void = { _ in }
    /// The photo is pinched (true) or let go (false).
    var zoom: (Bool) -> Void = { _ in }
}

/// One photo on the feed, after BeReal: who posted it, "● Live" while their night is on and how
/// long ago, the photos (a swipe away from the night's earlier ones, with dots under them), the
/// reactions and comments under them, and the newest comment. ⋯ holds Delete on mine, Report and Block on a
/// friend's.
struct PostCard: View {
    let item: PhotoFeedItem
    let now: Date
    let social: PostSocial
    let actions: PostActions
    /// Where this photo is among its night's, from `NightPhotoCarousel`; nil when it is the only one.
    var pager: PhotoPager? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.socialServices) private var services
    /// The last double tap: pulses its pill and pops 🍻 on the photo.
    @State private var bump: ReactionBump?
    /// The night's photo the pager rests on.
    @State private var shownPage: Int?
    /// A photo is pinched: the pager holds still and lets it grow past its edges.
    @State private var zooming = false

    var body: some View {
        let live = item.night.isLive(now: now)
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            PostHeader(item: item, now: now, openNight: actions.openNight, openProfile: actions.openProfile) {
                menu
            }
            // The photo and its stamp, one card; a night's photos side by side in the system's
            // pager, which tells a sideways swipe from the feed's scroll.
            Group {
                if let pager {
                    pages(pager, live: live)
                } else {
                    photoCard(item.post, live: live)
                }
            }
            // A pinched photo grows over the header and the reactions.
            .zIndex(1)
            if let pager {
                // The photo says "Photo 2 of 4" to VoiceOver itself.
                DSPageDots(count: pager.count, index: pager.index)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
            footer
            if let comment = social.latestComment {
                latest(comment)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: social.latestComment?.id)
    }

    private var menu: some View {
        Menu {
            if item.isMine {
                Button("Delete photo", role: .destructive, action: actions.delete)
            } else {
                Button("Report photo", action: actions.report)
                Button(role: .destructive, action: actions.block) {
                    // Verbatim, so an underscore in a username is never read as Markdown.
                    Text(verbatim: "Block @\(item.profile.username)")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .dsText(.body, weight: .semibold)
                .foregroundStyle(DSColor.textSecondary)
                .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More options")
    }

    // MARK: - The photos

    private func photoCard(_ post: PhotoPost, live: Bool) -> some View {
        VStack(spacing: .zero) {
            PostPhoto(post: post, accessibilityText: photoText(live: live), pop: bump?.id ?? 0,
                      onDoubleTap: doubleTap, onZoom: zoom, pager: pager)
                .zIndex(1)
            PostStamp(row: PostStampRow(post, night: item.night))
        }
    }

    /// The night's photos, newest first, a swipe apart; the header, stamp and reactions are the
    /// photo's the pager rests on (`pager.select`).
    private func pages(_ pager: PhotoPager, live: Bool) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: DSSpacing.xl) {
                ForEach(pager.posts.indices, id: \.self) { page in
                    photoCard(pager.posts[page], live: live)
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $shownPage)
        .scrollClipDisabled(zooming)
        .scrollDisabled(zooming)
        .onAppear { shownPage = pager.index }
        .onChange(of: shownPage) { _, page in
            if let page, page != pager.index { pager.select(page) }
        }
        // VoiceOver's Next photo and Previous photo.
        .onChange(of: pager.index) { _, page in
            guard shownPage != page else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { shownPage = page }
        }
    }

    private func zoom(_ on: Bool) {
        zooming = on
        actions.zoom(on)
    }

    // MARK: - Under the photo

    private var footer: some View {
        let count = social.commentCount ?? 0
        return HStack(spacing: DSSpacing.xs) {
            ReactionPills(counts: social.counts, mine: social.mine, bump: bump, onReact: actions.react)
            Spacer(minLength: DSSpacing.xs)
            Button(action: actions.openThread) {
                HStack(spacing: DSSpacing.xxs) {
                    Image(systemName: "bubble.left")
                    if count > 0 {
                        Text("\(count)")
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(count)))
                    }
                }
                .dsText(.footnote, weight: .semibold)
                .socialPill()
            }
            .buttonStyle(DSPlainButtonStyle())
            .fixedSize()
            .accessibilityLabel(social.commentCount == nil ? "Comments" : (count == 1 ? "1 comment" : "\(count) comments"))
            .accessibilityHint("Opens the comments")
        }
    }

    /// The newest comment in one line under the photo, as BeReal does; it opens the rest.
    private func latest(_ comment: ThreadComment) -> some View {
        Button(action: actions.openThread) {
            HStack(alignment: .firstTextBaseline, spacing: DSSpacing.xs) {
                Text(CommentWords.attributed(comment, withName: true))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text(FriendNightFormat.ago(now.timeIntervalSince(comment.at)))
                    .foregroundStyle(DSColor.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .dsText(.footnote)
            .frame(maxWidth: .infinity, minHeight: DSSize.rowCompact, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityLabel("Latest comment, @\(comment.username): \(comment.text)")
        .accessibilityHint("Opens the comments")
    }

    // MARK: - Actions

    /// A double tap: 🍻 (never taking it back), a light tap, a pulse on its pill and the pop.
    private func doubleTap() {
        services.haptic(.light)
        if social.mine != PhotoDoubleTap.reaction {
            actions.react(PhotoDoubleTap.reaction)
        }
        bump = ReactionBump(reaction: PhotoDoubleTap.reaction, id: (bump?.id ?? 0) &+ 1)
    }

    /// "@mariana's photo, live, 4 minutes ago": the stamp row under it says the rest.
    private func photoText(live: Bool) -> String {
        let who = item.isMine ? "Your photo" : "@\(item.profile.username)'s photo"
        let when = PostStatusLabel.spokenText(takenAt: item.post.takenAt, nightIsLive: live, now: now)
        return "\(who), \(when)"
    }
}
