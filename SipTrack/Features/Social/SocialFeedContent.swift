import SwiftUI

/// What sits under the posts: nothing, the no-friends state, the no-photos state, or two
/// placeholder posts while friends' photos load. Pure, so the order is tested.
nonisolated enum SocialFeedFooter: Equatable {
    case none
    /// No friends yet: what the feed is for, who sees what, and Add a friend.
    case noFriends
    /// Friends, but no photos from them yet (mine may be here).
    case noFriendPhotos
    /// Friends' photos haven't answered yet.
    case loading

    /// `nightsKnown`: friends have loaded, so "no friends" never flashes up at a cold start.
    /// `friendPhotosLoaded`: their photos have answered, so "no photos" never flashes up
    /// before the first ones arrive.
    static func pick(nightsKnown: Bool, hasFriends: Bool, hasFriendPosts: Bool,
                     friendPhotosLoaded: Bool) -> SocialFeedFooter {
        if nightsKnown && !hasFriends { return .noFriends }
        if hasFriendPosts { return .none }
        return friendPhotosLoaded ? .noFriendPhotos : .loading
    }
}

/// "1 friend request", "3 friend requests".
nonisolated enum FriendRequestsCopy {
    static func title(count: Int) -> String {
        count == 1 ? String(localized: "1 friend request") : String(localized: "\(count) friend requests")
    }
}

/// A post on its way, as a row in the feed's lazy list. Its own id, never the photo id its
/// posted card uses: with both in one LazyVStack, the swap from "Posting…" to posted kept the
/// old row on screen (blurred, spinning) though the feed's data had moved on, until the app
/// restarted. The 1.0.16 post trace showed the data right and the screen stale.
extension QueuedPost {
    nonisolated var feedRowID: String { "pending-\(photoId)" }
}

/// What the feed does when something in it is tapped; the host does the work.
struct SocialFeedActions {
    var openRequests: () -> Void = {}
    var openLive: (FeedItem) -> Void = { _ in }
    var addFriend: () -> Void = {}
    var retry: (QueuedPost) -> Void = { _ in }
    var discard: (QueuedPost) -> Void = { _ in }
    var deletePending: (QueuedPost) -> Void = { _ in }
    var retryFailed: ([QueuedPost]) -> Void = { _ in }
    var discardFailed: ([QueuedPost]) -> Void = { _ in }
    /// A post scrolled in: the next ones' photos start loading.
    var postAppeared: (PhotoFeedItem) -> Void = { _ in }
    /// The feed's width inside its margins, which is every photo's width.
    var widthChanged: (CGFloat) -> Void = { _ in }
    /// "leo is out too": the camera, for a photo at the same time.
    var openCamera: () -> Void = {}
    /// A ¡Salud! row: the friend's photo.
    var openCheers: (CheersPair) -> Void = { _ in }
}

/// My photos on their way: a card each while posting or failing on the night still running,
/// and failures of nights that are over folded into one row (`PhotoFeedOrdering.splitPending`).
struct SocialPendingRows {
    var cards: [QueuedPost] = []
    var collapsed: [QueuedPost] = []
    /// Posted, their answer unread (`FeedStore.myPostedAwaiting`).
    var postedAwaiting: Set<String> = []
    var offline = false
}

/// The Social feed, direction A ("now"): requests, friends out tonight, "leo is out too", my
/// photos on their way, then the photos of friends' nights and mine, newest first (a live
/// night's one by one, an ended night's on one card), with a ¡Salud! row over two photos posted
/// minutes apart.
struct SocialFeedContent<Card: View>: View {
    let now: Date
    var requestCount = 0
    var liveRow: [FeedItem] = []
    var pending = SocialPendingRows()
    var myProfile: FriendProfile?
    /// A friend out while I am too: "leo is out too", above the posts.
    var outToo: FriendProfile?
    let posts: [PhotoFeedItem]
    /// ¡Salud! pairs, each shown above the newer of its two posts.
    var cheers: [CheersPair] = []
    /// Each photo's card, when an ended night's photos share one (`FeedCards.cardIds`): a ¡Salud!
    /// shows above the card its newer photo is on.
    var cheersRow: [String: String] = [:]
    let footer: SocialFeedFooter
    /// The post whose photo is pinched: it draws over its neighbours and the feed holds still.
    var zoomedPostId: String?
    /// Bumped when Social is tapped again in the bar: back to the top.
    var scrollToTopTrigger = 0
    var actions = SocialFeedActions()
    /// False draws every row in a plain stack at its full height, for a picture of the whole
    /// feed: a scroll view's lazy rows don't all draw in one.
    var scrolls = true
    @ViewBuilder let card: (PhotoFeedItem) -> Card

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Back to the top goes to the top edge, under the bar's inset (a row went behind it on
    /// 1.0.33). Emptied once that scroll ends: a top edge left there was applied at every layout,
    /// a comment sheet's keyboard included, sending the feed back up and a few points sideways.
    @State private var position = ScrollPosition(idType: String.self)
    /// The feed's height between the top bar and the tab bar, for `PostCard` to fit in.
    @State private var visibleHeight: CGFloat?

    var body: some View {
        if scrolls {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DSSpacing.xl) { rows }
                    // The position follows the cards by id, so the feed holds still when an
                    // ended night's photos fold into one card above or under the one on show.
                    .scrollTargetLayout()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { actions.widthChanged($0) }
                    .padding(.horizontal, DSSpacing.m)
                    .padding(.vertical, DSSpacing.s)
            }
            .environment(\.feedVisibleHeight, visibleHeight.map { $0 - 2 * DSSpacing.s })
            .onGeometryChange(for: CGFloat.self) { $0.size.height - $0.safeAreaInsets.top - $0.safeAreaInsets.bottom } action: { visibleHeight = $0.rounded() }
            .scrollPosition($position)
            .scrollClipDisabled(zoomedPostId != nil)
            .scrollDisabled(zoomedPostId != nil)
            // Back at the top, or touched on the way: the top edge is let go of.
            .onScrollPhaseChange { _, phase in
                if phase == .idle || phase == .interacting, position.edge != nil { position = ScrollPosition(idType: String.self) }
            }
            .onChange(of: scrollToTopTrigger) { _, _ in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { position.scrollTo(edge: .top) }
            }
            .background(DSColor.background)
        } else {
            VStack(alignment: .leading, spacing: DSSpacing.xl) { rows }
                .padding(.horizontal, DSSpacing.m)
                .padding(.vertical, DSSpacing.s)
                .background(DSColor.background)
        }
    }

    @ViewBuilder
    private var rows: some View {
        if requestCount > 0 { requestsRow }
        if !liveRow.isEmpty {
            LiveNowRow(items: liveRow, now: now, onOpen: actions.openLive)
        }
        if let outToo {
            OutTooCard(friend: outToo, action: actions.openCamera)
        }
        ForEach(pending.cards, id: \.feedRowID) { queued in
            PendingPostCard(post: queued, profile: myProfile,
                            posted: pending.postedAwaiting.contains(queued.photoId),
                            offline: pending.offline, now: now,
                            onRetry: { actions.retry(queued) },
                            onDiscard: { actions.discard(queued) },
                            onDelete: { actions.deletePending(queued) })
        }
        if !pending.collapsed.isEmpty {
            FailedPostsRow(posts: pending.collapsed,
                           onRetry: { actions.retryFailed(pending.collapsed) },
                           onDiscard: { actions.discardFailed(pending.collapsed) })
        }
        ForEach(posts) { item in
            ForEach(cheers.filter { (cheersRow[$0.newerPostId] ?? $0.newerPostId) == item.id }) { pair in
                CheersPairRow(pair: pair) { actions.openCheers(pair) }
            }
            card(item)
                .zIndex(zoomedPostId == item.id ? 1 : 0)
                .onAppear { actions.postAppeared(item) }
        }
        footerView
    }

    private var requestsRow: some View {
        Button(action: actions.openRequests) {
            HStack(spacing: DSSpacing.xs) {
                Circle()
                    .fill(DSColor.accent)
                    .frame(width: DSSize.dot, height: DSSize.dot)
                    .accessibilityHidden(true)
                Text(FriendRequestsCopy.title(count: requestCount))
                    .dsText(.body, weight: .semibold)
                    .foregroundStyle(DSColor.textPrimary)
                Spacer(minLength: DSSpacing.xs)
                Image(systemName: "chevron.right")
                    .dsText(.footnote, weight: .semibold)
                    .foregroundStyle(DSColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DSSpacing.m)
            .frame(minHeight: DSSize.row)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityHint("Opens your friend requests")
    }

    @ViewBuilder
    private var footerView: some View {
        switch footer {
        case .none:
            EmptyView()
        case .noFriends:
            DSEmptyState(systemImage: "person.2", title: String(localized: "See your friends' nights"),
                         message: String(localized: "Add friends to see their photos while they're out. Only friends ever see yours.")) {
                Button("Add a friend", action: actions.addFriend)
                    .buttonStyle(.dsPrimary)
            }
        case .noFriendPhotos:
            DSEmptyState(systemImage: "photo.on.rectangle.angled", title: String(localized: "No photos from friends yet"),
                         message: String(localized: "Your friends' photos show up here as their nights get going."))
        case .loading:
            VStack(alignment: .leading, spacing: DSSpacing.xl) {
                PostSkeletonCard()
                PostSkeletonCard()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading photos")
        }
    }
}
