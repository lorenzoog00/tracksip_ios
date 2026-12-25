import SwiftUI

/// The feed's host: reads the stores and hands `SocialFeedContent` what to draw, then does
/// what is tapped in it. Friends' nights open from the out-tonight row or a post's "Live"; a
/// photo's comments come up in a sheet over the feed; a fresh ¡Salud! comes up full screen once.
struct SocialFeedScreen: View {
    @EnvironmentObject var friends: FriendsStore
    @Environment(Router.self) private var router
    @Environment(\.socialServices) private var services
    @Environment(\.showNotice) private var showNotice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clock) private var clock
    @EnvironmentObject private var launch: LaunchFeedState
    /// The photos, owned by SocialRootScreen.
    let photoFeed: FeedStore
    /// The night I'm out on; its photos are recounted when I delete one.
    @Environment(NightStore.self) private var nights
    /// Opens user search.
    let onAddFriend: () -> Void
    /// Opens the friend requests.
    let onOpenRequests: () -> Void
    /// True while this feed has its own sheet, alert or pushed screen up, so SocialRootScreen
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
    /// Bumped a beat after `cheersCue` changes.
    @State private var cheersBeat = 0
    /// The night pushed from the Live now row (after its half sheet) or a post's "Live".
    @State private var openedNight: FeedItem?
    @State private var peekedNight: FeedItem?
    /// "Open night" in the half sheet: pushed once the sheet has gone.
    @State private var nightToOpen: FeedItem?
    @State private var openedProfile: FriendProfile?
    /// My posts being deleted: gone from here at once, before the listener confirms it.
    @State private var deleting: Set<String> = []
    @StateObject private var actions = FriendActionCoordinator()
    /// The card whose photo is under two fingers.
    @State private var pinchedCard: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    /// The photos' width, so photos loaded ahead are loaded at the size their cards ask for.
    @State private var photoWidth: CGFloat = 0

    init(photoFeed: FeedStore, isCovered: Binding<Bool>, barCoverUp: Bool,
         onAddFriend: @escaping () -> Void, onOpenRequests: @escaping () -> Void) {
        self.photoFeed = photoFeed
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
            let pending = photoFeed.myPending.filter { !deleting.contains($0.photoId) }
            let split = PhotoFeedOrdering.splitPending(pending.reversed(),
                                                       activeEventId: nights.activeEvent?.id, now: now)
            SocialFeedContent(
                now: now,
                requestCount: friends.incoming.count,
                liveRow: liveRow,
                pending: SocialPendingRows(cards: split.cards, collapsed: split.collapsed,
                                           postedAwaiting: photoFeed.myPostedAwaiting, offline: photoFeed.isOffline),
                myProfile: friends.myProfile,
                posts: cards.map(\.lead),
                cheers: pairs,
                cheersRow: FeedCards.cardIds(cards),
                footer: SocialFeedFooter.pick(nightsKnown: friends.nightsKnown, hasFriends: !friends.friends.isEmpty,
                                              hasFriendPosts: posts.contains { !$0.isMine },
                                              friendPhotosLoaded: photoFeed.friendPhotosLoaded),
                holdsStill: pinchedCard != nil,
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
        .navigationDestination(isPresented: $openedNight.isPresent()) {
            if let openedNight { FriendNightScreen(item: openedNight).endsAboveAppTabBar() }
        }
        .navigationDestination(isPresented: $openedProfile.isPresent()) {
            if let openedProfile { FriendProfileScreen(profile: openedProfile).endsAboveAppTabBar() }
        }
        .sheet(item: $thread) { key in
            CommentsSheet(key: key, ownerName: threadOwnerName, typing: threadTyping)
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
        // A new ¡Salud! waits a beat: its card lands in the feed, or the launch logo fades, first.
        .task(id: cheersCue) {
            try? await clock.sleep(for: .milliseconds(600))
            if !Task.isCancelled { cheersBeat &+= 1 }
        }
        .onChange(of: cheersBeat) { _, _ in showNextCheers() }
        // Social back in front with one waiting.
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
        let feed = photoFeed
        return SocialFeedActions(
            openRequests: onOpenRequests,
            openLive: { peekedNight = $0 },
            addFriend: onAddFriend,
            // Retry on one that couldn't post; Retry now sends every waiting post now.
            retry: { $0.state == .failed ? feed.retry(localAssetIds: [$0.localAssetId]) : feed.makeDueNow() },
            discard: { post in takeAway { feed.discard(localAssetIds: [post.localAssetId]) } },
            deletePending: { confirmDelete($0) },
            retryFailed: { feed.retry(localAssetIds: $0.map(\.localAssetId)) },
            discardFailed: { posts in takeAway { feed.discard(localAssetIds: posts.map(\.localAssetId)) } },
            // A card came on screen, on its first page: what follows it loads ahead.
            postAppeared: { card in
                let first = pages[card.id]?.first ?? card
                loadPhotos(of: FeedPhotoPrefetch.posts(after: first.id, in: order))
            },
            widthChanged: { photoWidth = $0 },
            openCheers: { open($0.friend) }
        )
    }

    /// A photo's comments over the feed; from the comment button with the keyboard up.
    private func open(_ item: PhotoFeedItem, typing: Bool = false) {
        threadOwnerName = item.profile.username
        threadTyping = typing
        thread = item.threadKey
    }

    /// A card taken off the feed fades, and the ones under it close the gap.
    private func takeAway(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : DSMotion.travel, change)
    }

    /// The feed's ¡Salud! pairs, and whether the launch logo still covers it.
    private var cheersCue: [String] {
        Cheers.pairs(in: shownPosts(now: Date())).map(\.id) + (launch.isCovered ? ["covered"] : [])
    }

    /// The newest fresh ¡Salud! not shown yet, full screen, once: only while the feed is in
    /// front with nothing over it, the launch logo included.
    private func showNextCheers() {
        guard cheersUp == nil, !coverState, !barCoverUp, !launch.isCovered, scenePhase == .active,
              router.selectedTab == .social else { return }
        let now = Date()
        let shown = Cheers.decodeShown(cheersShown)
        guard let pair = Cheers.next(Cheers.pairs(in: shownPosts(now: now)), shown: Set(shown), now: now) else { return }
        cheersShown = Cheers.encodeShown(shown, adding: pair.id)
        cheersUp = pair
    }

    /// `item`, the photo on show of the card `cardId`: comments and reactions are that photo's,
    /// and a pinch holds the feed still. Another card letting go doesn't free it.
    private func postCard(_ item: PhotoFeedItem, now: Date, pager: PhotoPager?, cardId: String) -> some View {
        PhotoPostCard(item: item, now: now, pager: pager, actions: PostActions(
            openThread: { open(item, typing: true) },
            readThread: { open(item) },
            openNight: { openedNight = FeedItem(profile: item.profile, night: item.night) },
            openProfile: item.isMine ? nil : { openedProfile = item.profile },
            delete: { confirmDelete(item.post) },
            report: {
                // Hidden for me at once, and still hidden if the report fails (its notice
                // says so); then the thanks and the offer to block.
                takeAway { photoFeed.hide(item.post.id) }
                actions.reportPost(item.post, by: item.profile, store: friends)
            },
            block: { actions.blockTarget = item.profile },
            zoom: { on in if on { pinchedCard = cardId } else if pinchedCard == cardId { pinchedCard = nil } }
        ))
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
        services.prefetch(posts, FeedPhotoLoader.pixels(forWidth: photoWidth, scale: displayScale))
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
        confirmDelete(post.id, isLocal: photoFeed.isOnThisPhone(post), isPending: false) {
            await photoFeed.deletePost(post)
        }
    }

    /// One of my photos still on its way. One already posted that only waits for the feed may
    /// be live for friends, so it says so.
    private func confirmDelete(_ post: QueuedPost) {
        confirmDelete(post.photoId, isLocal: true, isPending: !photoFeed.isAwaitingFeed(localAssetId: post.localAssetId)) {
            await photoFeed.delete(localAssetId: post.localAssetId)
        }
    }

    private func confirmDelete(_ photoId: String, isLocal: Bool, isPending: Bool,
                               delete: @escaping () async -> Void) {
        showNotice(.deletePhoto(message: PhotoDeleteCopy.message(isLocal: isLocal, isPending: isPending)) {
            takeAway { _ = deleting.insert(photoId) }
            Task {
                await delete()
                nights.photoRevision += 1
            }
        })
    }
}

extension Notice {
    /// "Delete photo?" for one of my photos, wherever it shows; `message` says what goes
    /// (`PhotoDeleteCopy`).
    static func deletePhoto(message: String, delete: @escaping () -> Void) -> Notice {
        Notice(icon: "trash.fill", tone: .danger, title: String(localized: "Delete photo?"), message: message, actions: [
            NoticeAction(String(localized: "Delete photo"), kind: .destructive, handler: delete),
            NoticeAction(String(localized: "Cancel"), kind: .quiet)
        ])
    }
}
