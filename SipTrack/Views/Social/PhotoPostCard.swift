import SwiftUI

/// A post on the feed or a pushed photo, with its thread: holds the photo's `NightThreadStore`
/// while on screen and hands its reactions and comments to `PostCard`.
struct PhotoPostCard: View {
    let item: PhotoFeedItem
    let now: Date
    /// Where this photo is among its night's (`NightPhotoCarousel`); nil when it is the only one.
    var pager: PhotoPager? = nil
    /// The comments: true from the comment button, which brings the keyboard up with them.
    let onOpenThread: (Bool) -> Void
    let onOpenNight: () -> Void
    /// nil on my own posts.
    let onOpenProfile: (() -> Void)?
    let onDelete: () -> Void
    let onReport: () -> Void
    let onBlock: () -> Void
    /// The photo is pinched (true) or let go.
    var onZoom: (Bool) -> Void = { _ in }

    @EnvironmentObject private var friends: FriendsStore
    @ObservedObject private var store: NightThreadStore
    /// The store this card holds, released when it leaves the screen.
    @State private var heldStore: NightThreadStore?

    init(item: PhotoFeedItem, now: Date, pager: PhotoPager? = nil,
         onOpenThread: @escaping (Bool) -> Void, onOpenNight: @escaping () -> Void,
         onOpenProfile: (() -> Void)?, onDelete: @escaping () -> Void,
         onReport: @escaping () -> Void, onBlock: @escaping () -> Void,
         onZoom: @escaping (Bool) -> Void = { _ in }) {
        self.item = item
        self.now = now
        self.pager = pager
        self.onOpenThread = onOpenThread
        self.onOpenNight = onOpenNight
        self.onOpenProfile = onOpenProfile
        self.onDelete = onDelete
        self.onReport = onReport
        self.onBlock = onBlock
        self.onZoom = onZoom
        // The photo's own thread, shared with its comment sheet through the store cache.
        let myUid = FirebaseManager.shared.currentUserId() ?? ""
        _store = ObservedObject(wrappedValue: NightThreadStore.store(for: item.threadKey, myUid: myUid))
    }

    var body: some View {
        let blocked = friends.blockedUidSet
        PostCard(
            item: item,
            now: now,
            social: PostSocial(counts: store.summary.counts, mine: store.myReaction,
                               commentCount: store.summary.visibleCommentCount(blocked: blocked),
                               preview: CommentPreview.make(
                                   latest: store.summary.latest, sending: store.comments.filter(\.isPending), blocked: blocked,
                                   count: store.summary.visibleCommentCount(blocked: blocked))),
            actions: PostActions(openThread: { onOpenThread(true) }, readThread: { onOpenThread(false) },
                                 openNight: onOpenNight, openProfile: onOpenProfile,
                                 delete: onDelete, report: onReport, block: onBlock,
                                 react: { reaction in Task { await store.react(reaction) } },
                                 zoom: onZoom),
            pager: pager
        )
        .onAppear(perform: holdStore)
        .onDisappear {
            heldStore?.release()
            heldStore = nil
            onZoom(false)
        }
        .onChange(of: store.key) { _, _ in holdStore() }
    }

    /// The store listens while its card or its sheet is on screen.
    private func holdStore() {
        if let me = friends.myProfile?.username, !me.isEmpty { store.myUsername = me }
        guard heldStore !== store else { return }
        heldStore?.release()
        store.hold()
        heldStore = store
    }
}
