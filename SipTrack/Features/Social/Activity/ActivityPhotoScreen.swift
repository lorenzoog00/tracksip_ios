import SwiftUI

/// A photo opened from the bell, from its row or its push: its card as the feed shows it,
/// then, once, its comment sheet on its own, on the comment the row was about (marked). The
/// feed's copy when it has one; else its doc is read and shown on its night. Gone (deleted, its night over or no longer a friend's, reported from here, or its owner
/// blocked), it says so instead, and nothing of it shows.
struct ActivityPhotoScreen: View {
    let target: ActivityPhotoTarget
    private let photoFeed: FeedStore

    @EnvironmentObject private var friends: FriendsStore
    /// Recounts an open night's photos when I delete one from here.
    @Environment(NightStore.self) private var nights
    @Environment(\.showNotice) private var showNotice
    /// Waits out the push before the comment sheet comes up.
    @Environment(\.clock) private var clock
    @Environment(\.dismiss) private var dismiss
    /// Report and block, with the existing thanks and offer to block.
    @StateObject private var actions = FriendActionCoordinator()
    /// The post whose photo is being pinched, if any (`PhotoZoom`).
    @StateObject private var zoom = PhotoZoom()

    /// The photo's doc, read while the feed hasn't got the photo.
    @State private var read: PostRead?
    /// The comment sheet: up by itself once, marked, then from the card, unmarked.
    @State private var thread: ActivityPhotoTarget?
    /// The sheet came from the card's comment button: the keyboard comes up with it.
    @State private var threadTyping = false
    /// The target whose sheet has been up: it comes up by itself only once.
    @State private var sheetShownFor: String?
    /// The night pushed from the card's "● Live".
    @State private var openedNight: FeedItem?
    /// The profile pushed from the card's avatar or name.
    @State private var openedProfile: FriendProfile?
    /// The post reported from here: gone at once, from the feed or from its doc.
    @State private var reportedId: String?
    /// My post being deleted from here: a spinner until it's gone, then back.
    @State private var deletingId: String?
    /// On screen, and not under a night or profile pushed from here.
    @State private var onScreen = false
    /// On screen for as long as a push takes: a sheet presented during it is dropped.
    @State private var settled = false

    init(target: ActivityPhotoTarget, photoFeed: FeedStore) {
        self.target = target
        self.photoFeed = photoFeed
    }

    /// What the screen shows.
    private enum Shown {
        case loading, gone, photo(PhotoFeedItem)

        /// Which of the three it is: they fade into each other, a card that only changed doesn't.
        var phase: Int {
            switch self {
            case .loading: 0
            case .gone: 1
            case .photo: 2
            }
        }
    }

    /// The photo's doc as read: no post when it's gone (deleted, not a post, or no longer
    /// mine to see).
    private struct PostRead {
        let key: NightKey
        let post: PhotoPost?
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let state = shown(now: context.date)
            ZStack {
                switch state {
                case .loading:
                    ProgressView()
                        .tint(DSColor.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .gone:
                    // Deleted, its night over or no longer a friend's, reported from here, or its owner blocked.
                    DSEmptyState(systemImage: "moon.zzz", title: NightThreadCopy.unavailable)
                        .frame(maxHeight: .infinity)
                case .photo(let item):
                    card(item, now: context.date)
                }
            }
            .animation(DSMotion.fade, value: state.phase)
        }
        .background(DSColor.background.ignoresSafeArea())
        .navigationTitle(ActivityPhotoResolve.title(target: target, nights: shownNights, myUid: myUid))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationDestination(isPresented: $openedNight.isPresent()) {
            if let openedNight {
                FriendNightScreen(item: openedNight)
                    .endsAboveAppTabBar()
            }
        }
        .navigationDestination(isPresented: $openedProfile.isPresent()) {
            if let openedProfile {
                FriendProfileScreen(profile: openedProfile)
                    .endsAboveAppTabBar()
            }
        }
        .sheet(item: $thread) { sheet in
            CommentsSheet(
                key: sheet.key,
                ownerName: ActivityPhotoResolve.ownerName(target: sheet, nights: shownNights),
                highlightCommentId: sheet.commentId,
                typing: threadTyping
            )
        }
        .friendActionDialogs(actions)
        // The photo's doc, whenever the feed hasn't got the photo.
        .task(id: inFeed ? nil : target.key) { await syncRead() }
        .task {
            do { try await clock.sleep(for: .milliseconds(650)) } catch { return }
            settled = true
        }
        // Once the photo is up, its comment sheet comes up by itself, once.
        .task(id: showsPhoto && settled) { openSheetOnce() }
        .onAppear { onScreen = true }
        .onDisappear {
            onScreen = false
            settled = false
        }
        .endsAboveAppTabBar()
    }

    // MARK: - What shows

    private var myUid: String { friends.currentUid ?? "" }

    /// The nights a photo can show on: mine and friends', never anyone blocked.
    private var shownNights: [FeedItem] {
        let blocked = friends.blockedUidSet
        return (friends.feed + friends.myNights).filter { !blocked.contains($0.profile.uid) }
    }

    /// The feed has the photo, so its doc isn't read.
    private var inFeed: Bool {
        photoFeed.items.contains { $0.threadKey == target.key }
    }

    /// The photo is on screen.
    private var showsPhoto: Bool {
        if case .photo = shown(now: Date()) { return true }
        return false
    }

    /// The card while the photo is there and its night still up; a spinner while it is
    /// read, or deleted from here; "no longer available" once it's gone.
    private func shown(now: Date) -> Shown {
        guard let photoId = target.key.photoId, !photoId.isEmpty else { return .gone }
        if deletingId == photoId { return .loading }
        // Reported from here, or its owner blocked: never back, not even from its doc.
        guard reportedId != photoId, !photoFeed.isHidden(photoId),
              !friends.blockedUidSet.contains(target.key.owner)
        else { return .gone }
        let doc = read?.key == target.key ? read : nil
        if let item = ActivityPhotoResolve.item(target: target, feedItems: photoFeed.items, nights: shownNights,
                                                post: doc?.post, myUid: myUid) {
            // A photo shows exactly as long as its night does, as on the feed.
            return item.night.expiresAt > now ? .photo(item) : .gone
        }
        // Not read yet, or read again now that it has left the feed.
        guard let doc else { return .loading }
        // Read, on a night not listed yet: at launch the nights may still be coming in.
        if doc.post != nil, !friends.nightsKnown { return .loading }
        return .gone
    }

    // MARK: - Card

    private func card(_ item: PhotoFeedItem, now: Date) -> some View {
        ScrollView {
            PhotoPostCard(item: item, now: now, actions: PostActions(
                openThread: { openThread(typing: true) },
                readThread: { openThread(typing: false) },
                openNight: { openedNight = FeedItem(profile: item.profile, night: item.night) },
                // No profile of mine to open from here.
                openProfile: item.isMine ? nil : { openedProfile = item.profile },
                delete: { confirmDelete(item.post) },
                report: { report(item) },
                block: { actions.blockTarget = item.profile },
                zoom: { zoom.set(item.id, zooming: $0) }
            ))
            .padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.s)
        }
        // While the photo is pinched: it may grow past the screen's edges, which hold still.
        .scrollClipDisabled(zoom.postId != nil)
        .scrollDisabled(zoom.postId != nil)
    }

    // MARK: - Actions

    /// The comment sheet, on the comment the row was about, once the photo is up and the
    /// push has settled. Only ever once, and not after the sheet was opened from the card.
    private func openSheetOnce() {
        guard showsPhoto, settled, onScreen, thread == nil, sheetShownFor != target.id else { return }
        sheetShownFor = target.id
        threadTyping = false
        thread = target
    }

    /// The comment sheet again, from the card: nothing marked this time.
    private func openThread(typing: Bool) {
        var sheet = target
        sheet.commentId = nil
        sheetShownFor = target.id
        threadTyping = typing
        thread = sheet
    }

    /// Hidden for me at once, and still hidden if the report fails (its notice says so);
    /// then the thanks and the offer to block, over "no longer available". The screen stays
    /// until Back.
    private func report(_ item: PhotoFeedItem) {
        reportedId = item.post.id
        photoFeed.hide(item.post.id)
        actions.reportPost(item.post, by: item.profile, store: friends)
    }

    /// "Delete photo?", as on the feed.
    private func confirmDelete(_ post: PhotoPost) {
        let isLocal = photoFeed.isOnThisPhone(post)
        showNotice(.deletePhoto(message: PhotoDeleteCopy.message(isLocal: isLocal, isPending: false)) {
            deletePost(post)
        })
    }

    /// Once it's deleted, an open night screen recounts its photos and this screen goes
    /// back, unless it was left meanwhile.
    private func deletePost(_ post: PhotoPost) {
        deletingId = post.id
        Task {
            await photoFeed.deletePost(post)
            nights.photoRevision += 1
            if onScreen { dismiss() }
        }
    }

    // MARK: - Reading

    /// Reads the photo's doc while the feed hasn't got it: when opened, and again each time
    /// it leaves the feed (deleted, or pushed out of its night's page). Nothing is read for
    /// a photo that's gone anyway. A read that fails keeps the spinner and is tried again
    /// (`FeedStore.readPhoto`): a failed read never says "no longer available".
    private func syncRead() async {
        let key = target.key
        guard !inFeed else {
            // The feed's copy is shown; should it leave the feed, the doc is read again.
            if read != nil { read = nil }
            return
        }
        guard read?.key != key, let photoId = key.photoId, deletingId != photoId,
              reportedId != photoId, !photoFeed.isHidden(photoId),
              !friends.blockedUidSet.contains(key.owner)
        else { return }
        // The screen left, or wants another doc: this read is dropped.
        guard let found = await photoFeed.readPhoto(key), !Task.isCancelled else { return }
        switch found {
        case .found(let post): read = PostRead(key: key, post: post)
        case .gone: read = PostRead(key: key, post: nil)
        }
    }
}
