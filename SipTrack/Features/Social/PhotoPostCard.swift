import SwiftUI

/// A post on the feed or a pushed photo, with its thread: holds the photo's `ThreadStore`
/// while on screen and hands its reactions and comments to `PostCard`.
struct PhotoPostCard: View {
    let item: PhotoFeedItem
    let now: Date
    /// Where this photo is among its night's (`NightPhotoCarousel`); nil when it is alone.
    var pager: PhotoPager? = nil
    /// What its taps ask for. Its `react` is the card's own: the reaction goes to the store.
    let actions: PostActions

    @EnvironmentObject private var friends: FriendsStore
    private let store: ThreadStore

    init(item: PhotoFeedItem, now: Date, pager: PhotoPager? = nil, actions: PostActions) {
        self.item = item
        self.now = now
        self.pager = pager
        self.actions = actions
        // The photo's own thread, shared with its comment sheet through the store cache.
        store = ThreadStore.store(for: item.threadKey)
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
            actions: actionsReactingHere,
            pager: pager
        )
        // The store listens while its card or its sheet is on screen.
        .holdsThread(store)
        .background {
            ForEach(nearby) { Color.clear.holdsThread(ThreadStore.store(for: $0)) }
        }
        .onAppear(perform: syncUsername)
        .onChange(of: store.key) { _, _ in syncUsername() }
        .onDisappear { actions.zoom(false) }
    }

    /// The photo on show and those a swipe away, held too, so their reactions and comments are
    /// in before the swipe. None on a card of one photo.
    private var nearby: [NightKey] {
        guard let pager else { return [] }
        return pager.posts.indices.filter { abs($0 - pager.index) <= 1 }.map { page in
            let post = pager.posts[page]
            return NightKey(owner: post.owner, startedAt: post.startedAt, photoId: post.id)
        }
    }

    private var actionsReactingHere: PostActions {
        var actions = actions
        actions.react = { reaction in Task { await store.react(reaction) } }
        return actions
    }

    /// Shown on my comments while they send.
    private func syncUsername() {
        if let me = friends.myProfile?.username, !me.isEmpty { store.myUsername = me }
    }
}
