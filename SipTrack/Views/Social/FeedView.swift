import SwiftUI

/// The feed's host: reads the stores and hands `SocialFeedContent` what to draw, then does
/// what is tapped in it. Friends' nights open from the out-tonight row or a post's "Live"; a
/// photo's comments come up in a sheet over the feed; a fresh ¡Salud! comes up full screen once.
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
    /// The camera or the new-night sheet of the bar is up, or on its way down.
    let barCoverUp: Bool

    /// The photo whose comments are up, its poster's name, and whether the keyboard came too.
    @State private var thread: NightKey?
    @State private var threadOwnerName = ""
    @State private var threadTyping = false
    /// The ¡Salud! up full screen, and the pairs already shown on this phone.
    @State private var cheersUp: CheersPair?
    @AppStorage("social.cheersShown") private var cheersShown = ""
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

    init(photoFeed: PhotoFeedStore, isCovered: Binding<Bool>, barCoverUp: Bool,
         onAddFriend: @escaping () -> Void, onOpenRequests: @escaping () -> Void) {
        self._photoFeed = ObservedObject(wrappedValue: photoFeed)
        self._isCovered = isCovered
        self.barCoverUp = barCoverUp
        self.onAddFriend = onAddFriend
        self.onOpenRequests = onOpenRequests
    }

    var body: some View {
        // Read here, so the Router redraws this view when Social is tapped again.
        let reselect = router.socialReselect
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let posts = shownPosts(now: now)
            // Live photos one by one; an ended night's photos on one card.
            let cards = FeedCards.cards(posts, now: now)
            let pages = Dictionary(cards.map { ($0.id, $0.pages) }, uniquingKeysWith: { first, _ in first })
            let pairs = Cheers.pairs(in: posts)
            let liveRow = PhotoFeedOrdering.liveRow(nights: friends.feed, now: now)
            let tonight: [CheersPair] = pairs.filter { now.timeIntervalSince($0.at) < Self.tonight }
            let paired: Set<String> = Set(tonight.map { $0.friend.profile.uid })
            let outToo: FriendProfile? = Cheers.outTooFriend(liveRow, iCanPost: canPost, paired: paired, now: now)
            let split = PhotoFeedOrdering.splitPending(Array(photoFeed.myPending.reversed()),
                                                       activeEventId: appState.activeEvent?.id, now: now)
            SocialFeedContent(
                now: now,
                requestCount: friends.incoming.count,
                liveRow: liveRow,
                pending: SocialPendingRows(cards: split.cards, collapsed: split.collapsed,
                                           postedAwaiting: photoFeed.myPostedAwaiting, offline: postCenter.isOffline),
                myProfile: friends.myProfile,
                outToo: outToo,
                posts: cards.map(\.lead),
                cheers: pairs,
                cheersRow: FeedCards.cardIds(cards),
                footer: SocialFeedFooter.pick(nightsKnown: friends.nightsKnown, hasFriends: !friends.friends.isEmpty,
                                              hasFriendPosts: posts.contains { !$0.isMine },
                                              friendPhotosLoaded: photoFeed.friendPhotosLoaded),
                zoomedPostId: zoom.postId,
                scrollToTopTrigger: reselect,
                actions: feedActions(order: FeedCards.loadOrder(cards), pages: pages)
            ) { item in
                NightPhotoCarousel(pages: pages[item.id] ?? [item]) { page, pager in
                    postCard(page, now: now, pager: pager, cardId: item.id)
                }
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
        .sheet(item: $thread) { key in
            NightThreadSheet(key: key, ownerName: threadOwnerName, typing: threadTyping)
        }
        .fullScreenCover(item: $cheersUp, onDismiss: showNextCheers) { pair in
            CheersCover(pair: pair, myUid: friends.currentUid ?? "")
        }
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
            if !covered { showNextCheers() }
        }
        // A new ¡Salud!, or Social back in front with one waiting.
        .onChange(of: Cheers.pairs(in: shownPosts(now: Date())).map(\.id), initial: true) { _, _ in showNextCheers() }
        .onChange(of: router.selectedTab) { _, _ in showNextCheers() }
        .onChange(of: barCoverUp) { _, up in if !up { showNextCheers() } }
        // Back to the app, new posts at the top, or the photos' size known: the newest photos
        // start loading before their cards ask.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                loadNewestPhotos()
                showNextCheers()
            }
        }
        .onChange(of: photoFeed.items.prefix(FeedPhotoPrefetch.top).map(\.id)) { _, _ in loadNewestPhotos() }
        .onChange(of: photoWidth) { _, _ in loadNewestPhotos() }
    }

    /// `order`: the photos as the feed shows them (`FeedCards.loadOrder`); `pages`: each card's.
    private func feedActions(order: [PhotoFeedItem], pages: [String: [PhotoFeedItem]]) -> SocialFeedActions {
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
            // A card came on screen, on its first page: what follows it loads ahead.
            postAppeared: { card in
                let first = pages[card.id]?.first ?? card
                loadPhotos(of: FeedPhotoPrefetch.posts(after: first.id, in: order))
            },
            widthChanged: { photoWidth = $0 },
            openCamera: {
                guard let id = appState.activeEvent?.id else { return }
                router.open(.camera(eventId: id))
            },
            openCheers: { open($0.friend) }
        )
    }

    /// A photo's comments over the feed; from the comment button with the keyboard up.
    private func open(_ item: PhotoFeedItem, typing: Bool = false) {
        threadOwnerName = item.profile.username
        threadTyping = typing
        thread = item.threadKey
    }

    /// "leo is out too" only while I'm out on a night that posts.
    private var canPost: Bool {
        guard let night = appState.activeEvent, !night.isIncognito else { return false }
        return appState.postingIdentity.mayPost
    }

    /// A ¡Salud! from earlier tonight still counts: no second invite to the same friend.
    private static var tonight: TimeInterval { 6 * 60 * 60 }

    /// The newest fresh ¡Salud! not shown yet, full screen, once: only while the feed is in
    /// front with nothing over it.
    private func showNextCheers() {
        guard cheersUp == nil, !coverState, !barCoverUp, scenePhase == .active,
              router.selectedTab == .social else { return }
        let now = Date()
        let shown = Cheers.decodeShown(cheersShown)
        guard let pair = Cheers.next(Cheers.pairs(in: shownPosts(now: now)), shown: Set(shown), now: now) else { return }
        cheersShown = Cheers.encodeShown(shown, adding: pair.id)
        cheersUp = pair
    }

    /// `item`, the photo on show of the card `cardId`: comments and reactions are that photo's,
    /// and a pinch lifts the whole card.
    private func postCard(_ item: PhotoFeedItem, now: Date, pager: PhotoPager?, cardId: String) -> some View {
        PhotoPostCard(
            item: item,
            now: now,
            pager: pager,
            onOpenThread: { open(item, typing: $0) },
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
            onZoom: { zoom.set(cardId, zooming: $0) }
        )
    }

    /// A photo shows exactly as long as its night does.
    private func shownPosts(now: Date) -> [PhotoFeedItem] {
        photoFeed.items.filter { $0.night.expiresAt > now && !deleting.contains($0.id) }
    }

    /// Only while the feed is in front: Social stays alive under the other tabs once opened.
    private func loadNewestPhotos() {
        guard scenePhase == .active, router.selectedTab == .social else { return }
        let now = Date()
        loadPhotos(of: FeedPhotoPrefetch.first(FeedCards.loadOrder(FeedCards.cards(shownPosts(now: now), now: now))))
    }

    private func loadPhotos(of posts: [PhotoPost]) {
        guard !posts.isEmpty else { return }
        FeedPhotoLoader.shared.prefetch(posts, pixels: FeedPhotoLoader.pixels(forWidth: photoWidth, scale: displayScale))
    }

    /// The feed's own sheet, a pushed night or profile, or a report or block alert is up.
    private var coverState: Bool {
        let alertUp = actions.blockTarget != nil || actions.thanksTarget != nil
            || actions.reportTarget != nil || actions.removeTarget != nil
        return thread != nil || openedNight != nil || openedProfile != nil || peekedNight != nil || cheersUp != nil
            || alertUp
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
