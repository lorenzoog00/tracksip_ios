import SwiftUI

/// Small formatters shared by the feed and the friend night screen.
enum FriendNightFormat {
    static func bac(_ value: Double) -> String {
        String(format: "%.3f", max(0, value))
    }

    /// "42m" or "3h 12m".
    nonisolated static func duration(_ interval: TimeInterval) -> String {
        let minutes = wholeMinutes(interval)
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }

    /// "just now", "12m ago", "3h ago".
    static func ago(_ interval: TimeInterval) -> String {
        let minutes = wholeMinutes(interval)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        return "\(minutes / 60)h ago"
    }

    /// Whole minutes, 0 for negative or non-finite input, capped at 100 days so the
    /// Int conversion can never trap on a friend's bad data.
    nonisolated static func wholeMinutes(_ interval: TimeInterval) -> Int {
        guard interval.isFinite, interval > 0 else { return 0 }
        return Int(min(interval / 60, 144_000).rounded(.down))
    }

    static func drinkLabel(_ count: Int) -> String {
        count == 1 ? "1 drink" : "\(count) drinks"
    }

    /// Same icon keys as DrinkType; reuse its SF Symbol mapping.
    static func symbol(forIcon icon: String) -> String {
        DrinkType(
            id: "", name: "", defaultVolumeMl: 0, defaultAbv: 0, caloriesPerServing: 0,
            isPreset: false, icon: icon, colorHex: nil
        ).sfSymbol
    }
}

/// The line under "Delete photo?", saying what deleting does to this photo.
nonisolated enum PhotoDeleteCopy {
    /// `isLocal`: taken on this phone, so its copy in my night here goes too. `isPending`:
    /// still on its way, so nobody has it yet (and it is always on this phone).
    static func message(isLocal: Bool, isPending: Bool) -> String {
        if isPending { return "It won't be posted, and it's removed from your night." }
        return isLocal ? "It's removed for your friends and from your night." : "It's removed for your friends."
    }
}

/// Small green dot that breathes while a night is live: it swells and dims while a
/// soft ring spreads out of it. Static under Reduce Motion.
struct LiveDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    var body: some View {
        ZStack {
            if !reduceMotion {
                Circle()
                    .stroke(AppColors.success.opacity(pulsing ? 0 : 0.6), lineWidth: 1)
                    .frame(width: 8, height: 8)
                    .scaleEffect(pulsing ? 2.4 : 1)
            }
            Circle()
                .fill(AppColors.success)
                .frame(width: 8, height: 8)
                .scaleEffect(reduceMotion ? 1 : (pulsing ? 0.85 : 1))
                .opacity(reduceMotion ? 1 : (pulsing ? 0.45 : 1))
        }
        .frame(width: 8, height: 8)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
        .accessibilityHidden(true)
    }
}

/// The hub, photos first: the Live now row of friends out tonight, my photos still on
/// their way, then every photo from friends' nights and mine, newest first, scrolling under
/// the tab bar. Friends' nights open from the Live now row.
struct FeedView: View {
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var appState: AppState
    /// The photos, owned by SocialRootView.
    @ObservedObject var photoFeed: PhotoFeedStore
    /// Opens user search on Social's stack.
    let onAddFriend: () -> Void
    /// True while this feed has its own thread sheet up or a night or profile pushed, so
    /// SocialRootView knows a pushed thread can't present over it directly.
    @Binding var isCovered: Bool
    /// True while a night or profile is pushed from here, so Social's root has no bell. Not
    /// for the thread sheet or the alerts: the feed still shows under those.
    @Binding var isPushed: Bool

    /// The photo whose comment sheet is up.
    @State private var thread: NightKey?
    /// That photo's poster, for the sheet's title and mention suggestions.
    @State private var threadOwnerName = ""
    /// The night pushed from the Live now row or a post's "● Live".
    @State private var openedNight: FeedItem?
    /// A friend's night from the Live now row, in a half sheet (`FriendNightPeekSheet`).
    @State private var peekedNight: FeedItem?
    /// "Open night" in that sheet: pushed once the sheet has gone.
    @State private var nightToOpen: FeedItem?
    /// The friend whose profile was pushed by tapping a post's avatar or name.
    @State private var openedProfile: FriendProfile?
    /// My posts being deleted: gone from here at once, before the listener confirms it.
    @State private var deleting: Set<String> = []
    /// Report and block, with the existing thanks and offer to block.
    @StateObject private var actions = FriendActionCoordinator()
    /// Any open reaction picker; closed by a scroll or a tap elsewhere in the feed.
    @ObservedObject private var pickerFocus = ReactionPickerFocus.shared
    /// The post whose photo is being pinched, if any (`PhotoZoom`).
    @ObservedObject private var zoom = PhotoZoom.shared
    /// For "Waiting for network" on my posts on their way.
    @ObservedObject private var postCenter = PhotoPostCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    /// A post's photo's width, the feed's inside its margins: photos loaded ahead of their
    /// rows are loaded at the size their cards will ask for (`FeedPhotoLoader.pixels`).
    @State private var photoWidth: CGFloat = 0

    /// The top of the feed's scroll id.
    private static let topID = "hubTop"

    /// The room above the hub, under the Live now row, and the most between posts, so each
    /// photo stands on its own.
    private enum Rhythm {
        static let top: CGFloat = 12
        static let afterLiveRow: CGFloat = 20
        static let betweenPosts: CGFloat = 28
        /// Above an empty state, on top of the room under whatever comes before it.
        static let aboveEmptyState: CGFloat = 28
    }

    init(photoFeed: PhotoFeedStore, isCovered: Binding<Bool>, isPushed: Binding<Bool> = .constant(false),
         onAddFriend: @escaping () -> Void) {
        self._photoFeed = ObservedObject(wrappedValue: photoFeed)
        self._isCovered = isCovered
        self._isPushed = isPushed
        self.onAddFriend = onAddFriend
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let liveRow = PhotoFeedOrdering.liveRow(nights: friends.feed, now: now)
            let posts = shownPosts(now: now)
            ScrollViewReader { proxy in
                ScrollView {
                    // No spacing of its own: each part keeps its own room under it (Rhythm).
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // The feed's top margin, so scrolling back to it lands on the very top.
                        Color.clear
                            .frame(height: Rhythm.top)
                            .id(Self.topID)
                        if !liveRow.isEmpty {
                            LiveNowRow(items: liveRow, now: now) { item in
                                peekedNight = item
                            }
                            .padding(.bottom, Rhythm.afterLiveRow)
                        }
                        myPendingRows(now: now)
                        ForEach(posts) { item in
                            postCard(item, now: now)
                                .padding(.bottom, Rhythm.betweenPosts)
                                // A pinched photo draws over the posts around it.
                                .zIndex(zoom.postId == item.id ? 1 : 0)
                                // The next posts' photos start loading before they scroll
                                // in, so they are there when they do.
                                .onAppear {
                                    loadPhotos(of: FeedPhotoPrefetch.posts(after: item.id, in: posts))
                                }
                        }
                        // Only once friends are known, so it never flashes up at a cold
                        // start before the friends list has loaded.
                        if friends.nightsKnown && friends.friends.isEmpty {
                            emptyFriends
                        } else if !posts.contains(where: { !$0.isMine }) {
                            if photoFeed.friendPhotosLoaded {
                                // Only once friends' nights and their photos have answered, so
                                // it never flashes up before the first photos arrive.
                                noFriendPhotos
                            } else {
                                loadingPlaceholders
                            }
                        }
                    }
                    // A post's photo is as wide as the feed inside its margins.
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        photoWidth = width
                    }
                    .padding(.horizontal, 16)
                    // The tab bar's own inset keeps the last post clear of it.
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    // Only while a picker is open, so normal taps are untouched. Buttons and the
                    // reaction gestures inside the cards take precedence over this one.
                    .gesture(
                        TapGesture().onEnded { ReactionPickerFocus.dismiss(reduceMotion: reduceMotion) },
                        including: pickerFocus.isOpen ? .all : .subviews
                    )
                }
                // While a photo is pinched: it may grow past the feed's edges, and the feed
                // holds still under it.
                .scrollClipDisabled(zoom.postId != nil)
                .scrollDisabled(zoom.postId != nil)
                .onScrollPhaseChange { _, phase in
                    if phase.isScrolling { ReactionPickerFocus.dismiss(reduceMotion: reduceMotion) }
                }
                // Social tapped again in the tab bar.
                .onChange(of: appState.socialReselect) { _, _ in returnToTop(proxy) }
                // Pull to refresh: dead photo listeners attach again and waiting posts go.
                .refreshable {
                    await photoFeed.refresh()
                }
            }
        }
        .navigationDestination(isPresented: openedNightBinding) {
            if let openedNight {
                FriendNightView(item: openedNight)
                    .endsAboveAppTabBar()
            }
        }
        .navigationDestination(isPresented: openedProfileBinding) {
            if let openedProfile {
                FriendProfileView(profile: openedProfile)
                    .endsAboveAppTabBar()
            }
        }
        .sheet(item: $thread) { key in
            NightThreadSheet(key: key, ownerName: threadOwnerName)
        }
        .sheet(item: $peekedNight, onDismiss: {
            guard let next = nightToOpen else { return }
            nightToOpen = nil
            openedNight = next
        }) { item in
            // The night as it is now, not as it was at the tap: a drink they add while the
            // sheet is open shows up in it.
            let current = friends.feed.first { $0.id == item.id } ?? item
            FriendNightPeekSheet(item: current) {
                nightToOpen = current
                peekedNight = nil
            }
        }
        .friendActionDialogs(actions)
        // A deleted post the listener no longer delivers needs no hiding any more.
        .onChange(of: photoFeed.items.map(\.id)) { _, ids in
            let present = Set(ids)
            let gone = deleting.subtracting(present)
            if !gone.isEmpty { deleting.subtract(gone) }
        }
        .onAppear { reportCovered() }
        .onChange(of: thread) { _, _ in reportCovered() }
        .onChange(of: openedNight?.id) { _, _ in reportCovered() }
        .onChange(of: peekedNight?.id) { _, _ in reportCovered() }
        .onChange(of: openedProfile?.uid) { _, _ in reportCovered() }
        // The report and block alerts are presented too: a pushed thread can't land on them.
        .onChange(of: actions.blockTarget?.uid) { _, _ in reportCovered() }
        .onChange(of: actions.thanksTarget?.uid) { _, _ in reportCovered() }
        .onChange(of: actions.reportTarget?.uid) { _, _ in reportCovered() }
        .onChange(of: actions.removeTarget?.uid) { _, _ in reportCovered() }
        // Back to the app: the newest photos start loading at once, before their cards ask.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { loadNewestPhotos() }
        }
        // New posts at the top (the feed's first answer, a friend posting while I'm scrolled
        // down), or the photos' size known at last.
        .onChange(of: photoFeed.items.prefix(FeedPhotoPrefetch.top).map(\.id)) { _, _ in loadNewestPhotos() }
        .onChange(of: photoWidth) { _, _ in loadNewestPhotos() }
    }

    /// The posts the feed shows at `now`: a photo shows exactly as long as its night does.
    private func shownPosts(now: Date) -> [PhotoFeedItem] {
        photoFeed.items.filter { $0.night.expiresAt > now && !deleting.contains($0.id) }
    }

    /// The newest posts' photos start loading, only while the feed is in front: Social stays
    /// alive under the other tabs once opened.
    private func loadNewestPhotos() {
        guard scenePhase == .active, appState.selectedTab == .social else { return }
        loadPhotos(of: FeedPhotoPrefetch.first(shownPosts(now: Date())))
    }

    /// `posts`' photos start loading at the size their cards will ask for (none until the
    /// feed's width is known).
    private func loadPhotos(of posts: [PhotoPost]) {
        guard !posts.isEmpty else { return }
        FeedPhotoLoader.shared.prefetch(posts, pixels: FeedPhotoLoader.pixels(forWidth: photoWidth, scale: displayScale))
    }

    /// Social tapped again: a night or profile pushed from here pops, an open reaction
    /// picker closes, and the feed goes back to its top, the newest photos.
    private func returnToTop(_ proxy: ScrollViewProxy) {
        peekedNight = nil
        openedNight = nil
        openedProfile = nil
        ReactionPickerFocus.dismiss(reduceMotion: reduceMotion)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
            proxy.scrollTo(Self.topID, anchor: .top)
        }
    }

    /// The feed's own thread sheet, a night or profile pushed from it, or a report or block
    /// alert is up.
    private var feedOwnCoverUp: Bool {
        let alertUp = actions.blockTarget != nil || actions.thanksTarget != nil
            || actions.reportTarget != nil || actions.removeTarget != nil
        return thread != nil || openedNight != nil || openedProfile != nil || peekedNight != nil || alertUp
    }

    /// Tells SocialRootView what covers the feed, and whether a screen is pushed over it
    /// (`peekedNight` is a sheet).
    private func reportCovered() {
        let covered = feedOwnCoverUp
        if isCovered != covered { isCovered = covered }
        let pushed = openedNight != nil || openedProfile != nil
        if isPushed != pushed { isPushed = pushed }
    }

    /// My photos on their way, newest first like the photos under them: a card each while
    /// posting, or after failing on the night still running; failures of nights that are
    /// over fold into one compact row.
    @ViewBuilder
    private func myPendingRows(now: Date) -> some View {
        let newestFirst: [QueuedPost] = Array(photoFeed.myPending.reversed())
        let split = PhotoFeedOrdering.splitPending(newestFirst, activeEventId: appState.activeEvent?.id, now: now)
        // Their own row ids (`feedRowID`), never the photo id their posted card uses.
        ForEach(split.cards, id: \.feedRowID) { queued in
            pendingCard(queued, now: now)
                .padding(.bottom, Rhythm.betweenPosts)
        }
        if !split.collapsed.isEmpty {
            FailedPostsRow(posts: split.collapsed)
                .padding(.bottom, Rhythm.betweenPosts)
        }
    }

    private func pendingCard(_ queued: QueuedPost, now: Date) -> some View {
        PendingPostCard(
            post: queued,
            profile: friends.myProfile,
            posted: photoFeed.myPostedAwaiting.contains(queued.photoId),
            offline: postCenter.isOffline,
            now: now,
            onDelete: { confirmDelete(localAssetId: queued.localAssetId) }
        )
    }

    private func postCard(_ item: PhotoFeedItem, now: Date) -> some View {
        PhotoPostCard(
            item: item,
            now: now,
            onOpenThread: {
                threadOwnerName = item.profile.username
                thread = item.threadKey
            },
            onOpenNight: { openedNight = FeedItem(profile: item.profile, night: item.night) },
            // No profile of mine to open from here.
            onOpenProfile: item.isMine ? nil : { openedProfile = item.profile },
            onDelete: { confirmDelete(item.post) },
            onReport: {
                // Hidden for me at once, and still hidden if the report fails (its notice
                // says so); then the thanks and the offer to block.
                photoFeed.hide(item.post.id)
                actions.reportPost(item.post, by: item.profile)
            },
            onBlock: { actions.blockTarget = item.profile }
        )
    }

    /// One of my posted photos: off the feed, and off this phone when it was taken here,
    /// after a confirmation.
    private func confirmDelete(_ post: PhotoPost) {
        let isLocal = PhotoPostCenter.shared.isOnThisPhone(post)
        askToDelete(message: PhotoDeleteCopy.message(isLocal: isLocal, isPending: false)) {
            deleting.insert(post.id)
            Task {
                await PhotoPostCenter.shared.deletePost(post)
                // An open night screen recounts its photos.
                appState.nightPhotoRevision += 1
            }
        }
    }

    /// One of my photos still on its way: it leaves the queue and this phone. One that has
    /// already posted and only waits for the feed to show it may be live for friends, so
    /// it says so.
    private func confirmDelete(localAssetId: String) {
        let alreadyPosted = PhotoPostCenter.shared.awaitingFeed.contains { $0.localAssetId == localAssetId }
        askToDelete(message: PhotoDeleteCopy.message(isLocal: true, isPending: !alreadyPosted)) {
            Task {
                await PhotoPostCenter.shared.delete(localAssetId: localAssetId)
                appState.nightPhotoRevision += 1
            }
        }
    }

    /// "Delete photo?" over `message`; `perform` runs on Delete photo.
    private func askToDelete(message: String, _ perform: @escaping () -> Void) {
        NoticeCenter.shared.show(Notice(
            icon: "trash.fill",
            tone: .danger,
            title: "Delete photo?",
            message: message,
            actions: [
                NoticeAction("Delete photo", kind: .destructive, handler: perform),
                NoticeAction("Cancel", kind: .quiet)
            ]
        ))
    }

    private var openedNightBinding: Binding<Bool> {
        Binding(
            get: { openedNight != nil },
            set: { if !$0 { openedNight = nil } }
        )
    }

    private var openedProfileBinding: Binding<Bool> {
        Binding(
            get: { openedProfile != nil },
            set: { if !$0 { openedProfile = nil } }
        )
    }

    /// No friends yet, the first thing a new account sees on the hub: what the hub is for,
    /// who sees what, and the way to start.
    private var emptyFriends: some View {
        VStack(spacing: 0) {
            emptyStateHeader(
                icon: "person.2.fill",
                title: "See your friends' nights",
                message: "Add friends to see their photos while they're out. Only friends ever see yours."
            )
            // An outline, so it never competes with the floating control under it.
            Button(action: onAddFriend) {
                Text("Add a friend")
            }
            .buttonStyle(GoldOutlineButtonStyle())
            .padding(.top, 20)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .padding(.top, Rhythm.aboveEmptyState)
    }

    /// Friends' photos haven't answered yet: two placeholder posts where they will land, not
    /// a blank hub.
    private var loadingPlaceholders: some View {
        VStack(alignment: .leading, spacing: Rhythm.betweenPosts) {
            PostSkeletonCard()
            PostSkeletonCard()
        }
        .padding(.bottom, Rhythm.betweenPosts)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading photos")
    }

    /// Friends, but no photos from them yet (mine may be here). The floating control below
    /// is the way to post the first one.
    private var noFriendPhotos: some View {
        emptyStateHeader(
            icon: "photo.on.rectangle.angled",
            title: "No photos from friends yet",
            message: "Your friends' photos show up here as their nights get going."
        )
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .padding(.top, Rhythm.aboveEmptyState)
    }

    /// An empty state's icon in a soft circle, its title and the short line under it.
    private func emptyStateHeader(icon: String, title: String, message: String) -> some View {
        VStack(spacing: 0) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(AppColors.textSecondary)
                .frame(width: 64, height: 64)
                .background(Circle().fill(Color.white.opacity(0.06)))
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppColors.text)
                .multilineTextAlignment(.center)
                .padding(.top, 16)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(AppColors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
    }
}

/// A secondary button: a gold outline capsule with gold text, at least 50 pt tall. Dims
/// and shrinks a touch when pressed, without the shrink under Reduce Motion.
struct GoldOutlineButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(AppColors.accent)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28)
            .padding(.vertical, 12)
            .frame(minHeight: 50)
            .overlay {
                Capsule().strokeBorder(AppColors.accent, lineWidth: 1.5)
            }
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// A post on its way, as a row in the feed's lazy list. Its own id, never the photo id its
/// posted card uses: with both in one LazyVStack, the swap from "Posting…" to posted kept
/// the old row on screen (blurred, spinning) though the feed's data had moved on, until
/// the app restarted. The 1.0.16 post trace showed the data right and the screen stale.
extension QueuedPost {
    nonisolated var feedRowID: String { "pending-\(photoId)" }
}
