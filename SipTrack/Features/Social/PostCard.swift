import SwiftUI

/// A post's reactions and comments as they stand.
struct PostSocial: Equatable {
    var counts: [Reaction: Int] = [:]
    var mine: Reaction? = nil
    /// nil when some may be from people I blocked: no number then (the sheet has it).
    var commentCount: Int? = 0
    /// The newest comments from people I haven't blocked, and "View all N comments".
    var preview = CommentPreview()
}

/// How tall a post may be to show whole on the feed's screen; nil off the feed.
extension EnvironmentValues { @Entry var feedVisibleHeight: CGFloat? = nil }

/// What a post's card asks of the screen it is on.
struct PostActions {
    /// The comment button: the comments, keyboard up.
    var openThread: () -> Void = {}
    /// "View all" and the comment lines: the comments to read.
    var readThread: () -> Void = {}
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

/// One photo on the feed, after BeReal: who, "● Live" and how long ago, the photo and its stamp,
/// reactions, comments and the newest of them. An ended night's photos share one card, a swipe
/// apart with dots, its header saying when it ended. ⋯: Delete on mine, Report and Block.
struct PostCard: View {
    let item: PhotoFeedItem
    let now: Date
    let social: PostSocial
    let actions: PostActions
    /// Where this photo is among its night's, from `NightPhotoCarousel`; nil when it is alone.
    var pager: PhotoPager? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.socialServices) private var services
    /// The last double tap: pulses its pill and pops 🍻 on the photo.
    @State private var bump: ReactionBump?
    /// The night's photo the pager rests on.
    @State private var shownPage: Int?
    /// A photo is pinched: the pager holds still and lets it grow past its edges.
    @State private var zooming = false
    @Environment(\.feedVisibleHeight) private var visibleHeight
    /// The card's width, and its height but its photo's.
    @State private var measured: CGSize?

    init(item: PhotoFeedItem, now: Date, social: PostSocial, actions: PostActions, pager: PhotoPager? = nil) {
        self.item = item
        self.now = now
        self.social = social
        self.actions = actions
        self.pager = pager
        // The pager's first layout already rests on its page.
        _shownPage = State(initialValue: pager?.index)
    }

    var body: some View {
        let live = item.night.isLive(now: now)
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            PostHeader(item: item, now: now, openNight: actions.openNight, openProfile: actions.openProfile,
                       saysNightEnd: pager != nil) {
                menu
            }
            // An ended night's photos in the system's pager: it tells a sideways swipe from the scroll.
            Group {
                if let pager {
                    pages(pager, live: live)
                } else {
                    photoCard(item.post, live: live, pager: nil)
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
            CommentPreviewLines(preview: social.preview, open: actions.readThread)
        }
        // Card and photo in one reading: two, a layout apart, chased each other forever.
        .onGeometryChange(for: CGSize.self) { let w = $0.size.width
            return CGSize(width: w.rounded(), height: ($0.size.height - w / photoRatio).rounded())
        } action: { size in if measured.map({ abs($0.height - size.height) > 1 || $0.width != size.width }) ?? true { measured = size } }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: social.preview)
    }

    // MARK: - The photos

    /// A photo and its stamp, each page its own (`pager`: VoiceOver reads its number). As wide as
    /// the feed, shorter than 3:4 when a whole one would push the rest of the post off the screen.
    private func photoCard(_ post: PhotoPost, live: Bool, pager: PhotoPager?) -> some View {
        VStack(spacing: .zero) {
            PostPhoto(post: post, accessibilityText: photoText(post, live: live), pop: bump?.id ?? 0,
                      onDoubleTap: doubleTap, onZoom: zoom, pager: pager, ratio: photoRatio)
                .zIndex(1)
            PostStamp(row: PostStampRow(post, night: item.night))
        }
    }

    /// The night's photos a swipe apart; the rest is the one the pager rests on's (`pager.select`).
    private func pages(_ pager: PhotoPager, live: Bool) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: DSSpacing.xl) {
                ForEach(pager.posts.indices, id: \.self) { page in
                    photoCard(pager.posts[page], live: live,
                              pager: PhotoPager(posts: pager.posts, index: page, select: pager.select))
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

    /// The photo's width over its height: 3:4, or wider for the post to fit (a narrower photo
    /// cut its stamp to "Te…" on 1.0.40). Never wider than 5:4: at the largest text it scrolls.
    private var photoRatio: CGFloat {
        guard let visibleHeight, let measured, visibleHeight > measured.height else { return 3 / 4 }
        return min(max(measured.width / (visibleHeight - measured.height), 3 / 4), 5 / 4)
    }

    private func zoom(_ on: Bool) {
        zooming = on
        actions.zoom(on)
    }

    private var menu: some View {
        Menu {
            if item.isMine {
                Button("Delete photo", role: .destructive, action: actions.delete)
            } else {
                Button("Report photo", action: actions.report)
                Button(role: .destructive, action: actions.block) {
                    // Verbatim, so an underscore in a username is never read as Markdown.
                    Text(String(localized: "Block @\(item.profile.username)"))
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
    private func photoText(_ post: PhotoPost, live: Bool) -> String {
        let who = item.isMine ? String(localized: "Your photo") : String(localized: "@\(item.profile.username)'s photo")
        let when = PostStatusLabel.spokenText(takenAt: post.takenAt, nightIsLive: live, now: now)
        return "\(who), \(when)"
    }
}
