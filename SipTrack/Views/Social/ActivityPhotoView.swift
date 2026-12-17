import SwiftUI
import FirebaseFirestore

/// A photo opened from the bell, from its row or its push: its card as the feed shows it,
/// then, once, its comment sheet on its own, on the comment the row was about (marked in
/// gold). The feed's copy when it has one; else its doc is read and shown on its night.
/// Gone (deleted, its night over or no longer a friend's, reported from here, or its owner
/// blocked), it says so instead, and nothing of it shows.
struct ActivityPhotoView: View {
    let target: ActivityPhotoTarget
    @ObservedObject private var photoFeed: PhotoFeedStore

    @EnvironmentObject private var friends: FriendsStore
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Report and block, with the existing thanks and offer to block.
    @StateObject private var actions = FriendActionCoordinator()
    /// Any open reaction picker; closed by a scroll or a tap elsewhere on the screen.
    @ObservedObject private var pickerFocus = ReactionPickerFocus.shared
    /// The post whose photo is being pinched, if any (`PhotoZoom`).
    @ObservedObject private var zoom = PhotoZoom.shared

    /// The photo's doc, read while the feed hasn't got the photo.
    @State private var read: PostRead?
    /// The comment sheet: up by itself once, marked, then from the card, unmarked.
    @State private var thread: ActivityPhotoTarget?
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

    init(target: ActivityPhotoTarget, photoFeed: PhotoFeedStore) {
        self.target = target
        self._photoFeed = ObservedObject(wrappedValue: photoFeed)
    }

    /// What the screen shows.
    private enum Shown {
        case loading, gone, photo(PhotoFeedItem)
    }

    /// The photo's doc as read: no post when it's gone (deleted, not a post, or no longer
    /// mine to see). A read that failed stores nothing; it is tried again.
    private struct PostRead {
        let key: NightKey
        let post: PhotoPost?
    }

    /// What one read of the photo's doc found.
    private enum ReadOutcome {
        case found(PhotoPost)
        /// Deleted, not a post, or no longer mine to see: "no longer available".
        case gone
        /// Offline, timed out or any other error: nothing known about the photo yet.
        case failed
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            switch shown(now: context.date) {
            case .loading:
                ProgressView()
                    .tint(AppColors.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .gone:
                unavailable
            case .photo(let item):
                card(item, now: context.date)
            }
        }
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(ActivityPhotoResolve.title(target: target, nights: nights, myUid: myUid))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationDestination(isPresented: openedNightBinding) {
            if let openedNight {
                FriendNightView(item: openedNight)
                    .endsAboveAppTabBar()
            }
        }
        .navigationDestination(isPresented: openedProfileBinding) {
            if let openedProfile {
                FriendProfileScreen(profile: openedProfile)
                    .endsAboveAppTabBar()
            }
        }
        .sheet(item: $thread) { sheet in
            NightThreadSheet(
                key: sheet.key,
                ownerName: ActivityPhotoResolve.ownerName(target: sheet, nights: nights),
                highlightCommentId: sheet.commentId
            )
        }
        .friendActionDialogs(actions)
        // The photo's doc, whenever the feed hasn't got the photo.
        .task(id: docWanted) { await syncRead() }
        // Once the photo is up, its comment sheet comes up by itself, once.
        .task(id: showsPhoto) { await openSheetOnce() }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .endsAboveAppTabBar()
    }

    // MARK: - What shows

    private var myUid: String { FirebaseManager.shared.currentUserId() ?? "" }

    /// The nights a photo can show on: mine and friends', never anyone blocked.
    private var nights: [FeedItem] {
        let blocked = friends.blockedUidSet
        return (friends.feed + friends.myNights).filter { !blocked.contains($0.profile.uid) }
    }

    /// The feed has the photo, so its doc isn't read.
    private var inFeed: Bool {
        photoFeed.items.contains { $0.threadKey == target.key }
    }

    /// The photo whose doc is wanted: none while the feed has it.
    private var docWanted: NightKey? { inFeed ? nil : target.key }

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
        if let item = ActivityPhotoResolve.item(target: target, feedItems: photoFeed.items, nights: nights,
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
            PhotoPostCard(
                item: item,
                now: now,
                onOpenThread: { openThread() },
                onOpenNight: { openedNight = FeedItem(profile: item.profile, night: item.night) },
                // No profile of mine to open from here.
                onOpenProfile: item.isMine ? nil : { openedProfile = item.profile },
                onDelete: { confirmDelete(item.post) },
                onReport: { report(item) },
                onBlock: { actions.blockTarget = item.profile }
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // Only while a picker is open, so normal taps are untouched. Buttons and the
            // reaction gestures inside the card take precedence over this one.
            .gesture(
                TapGesture().onEnded { ReactionPickerFocus.dismiss(reduceMotion: reduceMotion) },
                including: pickerFocus.isOpen ? .all : .subviews
            )
        }
        // While the photo is pinched: it may grow past the screen's edges, which hold still.
        .scrollClipDisabled(zoom.postId != nil)
        .scrollDisabled(zoom.postId != nil)
        .onScrollPhaseChange { _, phase in
            if phase.isScrolling { ReactionPickerFocus.dismiss(reduceMotion: reduceMotion) }
        }
    }

    /// Deleted, its night over or no longer a friend's, reported from here, or its owner blocked.
    private var unavailable: some View {
        VStack(spacing: 8) {
            Image(systemName: "moon.zzz")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(AppColors.textTertiary)
                .accessibilityHidden(true)
            Text(NightThreadCopy.unavailable)
                .font(.headline)
                .foregroundStyle(AppColors.text)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 16)
    }

    // MARK: - Actions

    /// The comment sheet, on the comment the row was about, once the photo is up and the
    /// push has settled (a sheet presented during it is dropped). Only ever once, and not
    /// after the sheet was opened from the card.
    private func openSheetOnce() async {
        guard showsPhoto, sheetShownFor != target.id else { return }
        try? await Task.sleep(for: .milliseconds(650))
        guard !Task.isCancelled, showsPhoto, onScreen, thread == nil, sheetShownFor != target.id else { return }
        sheetShownFor = target.id
        thread = target
    }

    /// The comment sheet again, from the card: nothing marked this time.
    private func openThread() {
        var sheet = target
        sheet.commentId = nil
        sheetShownFor = target.id
        thread = sheet
    }

    /// Hidden for me at once, and still hidden if the report fails (its notice says so);
    /// then the thanks and the offer to block, over "no longer available". The screen stays
    /// until Back.
    private func report(_ item: PhotoFeedItem) {
        reportedId = item.post.id
        photoFeed.hide(item.post.id)
        actions.reportPost(item.post, by: item.profile)
    }

    /// "Delete photo?", as on the feed.
    private func confirmDelete(_ post: PhotoPost) {
        let isLocal = PhotoPostCenter.shared.isOnThisPhone(post)
        NoticeCenter.shared.show(Notice(
            icon: "trash.fill",
            tone: .danger,
            title: "Delete photo?",
            message: PhotoDeleteCopy.message(isLocal: isLocal, isPending: false),
            actions: [
                NoticeAction("Delete photo", kind: .destructive, handler: { deletePost(post) }),
                NoticeAction("Cancel", kind: .quiet)
            ]
        ))
    }

    /// Once it's deleted, an open night screen recounts its photos and this screen goes
    /// back, unless it was left meanwhile.
    private func deletePost(_ post: PhotoPost) {
        deletingId = post.id
        let appState = self.appState
        Task {
            await PhotoPostCenter.shared.deletePost(post)
            appState.nightPhotoRevision += 1
            if onScreen { dismiss() }
        }
    }

    private var openedNightBinding: Binding<Bool> {
        Binding(get: { openedNight != nil }, set: { if !$0 { openedNight = nil } })
    }

    private var openedProfileBinding: Binding<Bool> {
        Binding(get: { openedProfile != nil }, set: { if !$0 { openedProfile = nil } })
    }

    // MARK: - Reading

    /// Reads the photo's doc while the feed hasn't got it: when opened, and again each time
    /// it leaves the feed (deleted, or pushed out of its night's page). Nothing is read for
    /// a photo that's gone anyway. A read that fails (offline, a timeout) keeps the spinner
    /// and is tried again after 2, 4 and 8 s, then every 10 s, for as long as the screen
    /// wants the doc: a failed read never says "no longer available".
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
        var failures = 0
        while !Task.isCancelled {
            let outcome = await Self.readPost(key)
            // The screen left, or wants another doc: this read is dropped.
            guard !Task.isCancelled else { return }
            switch outcome {
            case .found(let post):
                read = PostRead(key: key, post: post)
                return
            case .gone:
                read = PostRead(key: key, post: nil)
                return
            case .failed:
                // 2, 4 and 8 s, then every 10 s. Cancelled, the wait throws and nothing more
                // is read.
                let seconds = failures < 3 ? 2 << failures : 10
                failures += 1
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            }
        }
    }

    /// `night_photos/{owner}/nights/{startedAt}/photos/{photoId}`, where the feed reads its
    /// photos. Gone when the ids can't name a doc, the doc doesn't exist or doesn't parse,
    /// or the read is denied (no longer a friend's photo, or a block either way). Failed on
    /// any other error (offline, a timeout), which says nothing about the photo.
    private static func readPost(_ key: NightKey) async -> ReadOutcome {
        guard let photoId = key.photoId, isDocId(key.owner), isDocId(photoId) else { return .gone }
        do {
            let snap = try await Firestore.firestore()
                .collection("night_photos").document(key.owner)
                .collection("nights").document(String(key.startedAt))
                .collection("photos").document(photoId)
                .getDocument()
            guard let data = snap.data(),
                  let post = PhotoPost.parse(data, id: photoId, owner: key.owner,
                                             startedAt: key.startedAt)
            else { return .gone }
            return .found(post)
        } catch let error as NSError
            where error.domain == FirestoreErrorDomain
               && error.code == FirestoreErrorCode.permissionDenied.rawValue {
            return .gone
        } catch {
            return .failed
        }
    }

    /// One path segment: never empty and never with a "/", or the reference can't be made.
    private static func isDocId(_ value: String) -> Bool {
        !value.isEmpty && !value.contains("/")
    }
}
