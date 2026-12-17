import SwiftUI

/// The feed's host: reads the stores and hands `SocialFeedContent` what to draw, then does
/// what is tapped in it. Friends' nights open from the Live now row or a post's "Live".
struct FeedView: View {
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var appState: AppState
    @Environment(Router.self) private var router
    /// The photos, owned by SocialRootView.
    @ObservedObject var photoFeed: PhotoFeedStore
    /// Opens user search.
    let onAddFriend: () -> Void
    /// Opens the friend requests.
    let onOpenRequests: () -> Void
    /// True while this feed has its own sheet, alert or pushed screen up, so SocialRootView
    /// resets its stack before a tapped activity push lands (`openPendingActivity`).
    @Binding var isCovered: Bool

    /// The photo whose comment sheet is up, and its poster's name.
    @State private var thread: NightKey?
    @State private var threadOwnerName = ""
    /// The night pushed from the Live now row (after its half sheet) or a post's "Live".
    @State private var openedNight: FeedItem?
    @State private var peekedNight: FeedItem?
    /// "Open night" in the half sheet: pushed once the sheet has gone.
    @State private var nightToOpen: FeedItem?
    @State private var openedProfile: FriendProfile?
    /// My posts being deleted: gone from here at once, before the listener confirms it.
    @State private var deleting: Set<String> = []
    @StateObject private var actions = FriendActionCoordinator()
    @StateObject private var zoom = PhotoZoom()
    @ObservedObject private var postCenter = PhotoPostCenter.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    /// The photos' width, so photos loaded ahead are loaded at the size their cards ask for.
    @State private var photoWidth: CGFloat = 0

    init(photoFeed: PhotoFeedStore, isCovered: Binding<Bool>,
         onAddFriend: @escaping () -> Void, onOpenRequests: @escaping () -> Void) {
        self._photoFeed = ObservedObject(wrappedValue: photoFeed)
        self._isCovered = isCovered
        self.onAddFriend = onAddFriend
        self.onOpenRequests = onOpenRequests
    }

    var body: some View {
        // Read here, so the Router redraws this view when Social is tapped again.
        let reselect = router.socialReselect
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let posts = shownPosts(now: now)
            let split = PhotoFeedOrdering.splitPending(Array(photoFeed.myPending.reversed()),
                                                       activeEventId: appState.activeEvent?.id, now: now)
            SocialFeedContent(
                now: now,
                requestCount: friends.incoming.count,
                liveRow: PhotoFeedOrdering.liveRow(nights: friends.feed, now: now),
                pending: SocialPendingRows(cards: split.cards, collapsed: split.collapsed,
                                           postedAwaiting: photoFeed.myPostedAwaiting, offline: postCenter.isOffline),
                myProfile: friends.myProfile,
                posts: posts,
                footer: SocialFeedFooter.pick(nightsKnown: friends.nightsKnown, hasFriends: !friends.friends.isEmpty,
                                              hasFriendPosts: posts.contains { !$0.isMine },
                                              friendPhotosLoaded: photoFeed.friendPhotosLoaded),
                zoomedPostId: zoom.postId,
                scrollToTopTrigger: reselect,
                actions: feedActions(posts: posts)
            ) { item in
                postCard(item, now: now)
            }
            // Pull to refresh: dead photo listeners attach again and waiting posts go.
            .refreshable { await photoFeed.refresh() }
        }
        .navigationDestination(isPresented: Binding(get: { openedNight != nil }, set: { if !$0 { openedNight = nil } })) {
            if let openedNight { FriendNightView(item: openedNight).endsAboveAppTabBar() }
        }
        .navigationDestination(isPresented: Binding(get: { openedProfile != nil }, set: { if !$0 { openedProfile = nil } })) {
            if let openedProfile { FriendProfileScreen(profile: openedProfile).endsAboveAppTabBar() }
        }
        .sheet(item: $thread) { NightThreadSheet(key: $0, ownerName: threadOwnerName) }
        .sheet(item: $peekedNight, onDismiss: {
            guard let next = nightToOpen else { return }
            nightToOpen = nil
            openedNight = next
        }) { item in
            // The night as it is now: a drink they add while the sheet is up shows in it.
            let current = friends.feed.first { $0.id == item.id } ?? item
            FriendNightPeekSheet(item: current) {
                nightToOpen = current
                peekedNight = nil
            }
        }
        .friendActionDialogs(actions)
        // A deleted post the listener no longer delivers needs no hiding any more.
        .onChange(of: photoFeed.items.map(\.id)) { _, ids in deleting.formIntersection(ids) }
        .onChange(of: router.socialReselect) { _, _ in
            peekedNight = nil
            openedNight = nil
            openedProfile = nil
        }
        .onChange(of: coverState, initial: true) { _, covered in
            if isCovered != covered { isCovered = covered }
        }
        // Back to the app, new posts at the top, or the photos' size known: the newest photos
        // start loading before their cards ask.
        .onChange(of: scenePhase) { _, phase in if phase == .active { loadNewestPhotos() } }
        .onChange(of: photoFeed.items.prefix(FeedPhotoPrefetch.top).map(\.id)) { _, _ in loadNewestPhotos() }
        .onChange(of: photoWidth) { _, _ in loadNewestPhotos() }
    }

    private func feedActions(posts: [PhotoFeedItem]) -> SocialFeedActions {
        let center = PhotoPostCenter.shared
        return SocialFeedActions(
            openRequests: onOpenRequests,
            openLive: { peekedNight = $0 },
            addFriend: onAddFriend,
            // Retry on one that couldn't post; Retry now sends every waiting post now.
            retry: { $0.state == .failed ? center.retry($0.localAssetId) : center.makeDueNow() },
            discard: { center.discard(localAssetIds: [$0.localAssetId]) },
            deletePending: { confirmDelete(localAssetId: $0.localAssetId) },
            retryFailed: { center.retry(localAssetIds: $0.map(\.localAssetId)) },
            discardFailed: { center.discard(localAssetIds: $0.map(\.localAssetId)) },
            postAppeared: { loadPhotos(of: FeedPhotoPrefetch.posts(after: $0.id, in: posts)) },
            widthChanged: { photoWidth = $0 }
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
            onOpenProfile: item.isMine ? nil : { openedProfile = item.profile },
            onDelete: { confirmDelete(item.post) },
            onReport: {
                // Hidden for me at once, and still hidden if the report fails (its notice
                // says so); then the thanks and the offer to block.
                photoFeed.hide(item.post.id)
                actions.reportPost(item.post, by: item.profile)
            },
            onBlock: { actions.blockTarget = item.profile },
            onZoom: { zoom.set(item.id, zooming: $0) }
        )
    }

    /// A photo shows exactly as long as its night does.
    private func shownPosts(now: Date) -> [PhotoFeedItem] {
        photoFeed.items.filter { $0.night.expiresAt > now && !deleting.contains($0.id) }
    }

    /// Only while the feed is in front: Social stays alive under the other tabs once opened.
    private func loadNewestPhotos() {
        guard scenePhase == .active, router.selectedTab == .social else { return }
        loadPhotos(of: FeedPhotoPrefetch.first(shownPosts(now: Date())))
    }

    private func loadPhotos(of posts: [PhotoPost]) {
        guard !posts.isEmpty else { return }
        FeedPhotoLoader.shared.prefetch(posts, pixels: FeedPhotoLoader.pixels(forWidth: photoWidth, scale: displayScale))
    }

    /// The feed's own sheet, a pushed night or profile, or a report or block alert is up.
    private var coverState: Bool {
        let alertUp = actions.blockTarget != nil || actions.thanksTarget != nil
            || actions.reportTarget != nil || actions.removeTarget != nil
        return thread != nil || openedNight != nil || openedProfile != nil || peekedNight != nil || alertUp
    }

    /// One of my posted photos: off the feed, and off this phone when it was taken here.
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

    /// One of my photos still on its way. One already posted that only waits for the feed may
    /// be live for friends, so it says so.
    private func confirmDelete(localAssetId: String) {
        let alreadyPosted = PhotoPostCenter.shared.awaitingFeed.contains { $0.localAssetId == localAssetId }
        askToDelete(message: PhotoDeleteCopy.message(isLocal: true, isPending: !alreadyPosted)) {
            Task {
                await PhotoPostCenter.shared.delete(localAssetId: localAssetId)
                appState.nightPhotoRevision += 1
            }
        }
    }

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
}
