import SwiftUI

/// Small formatters shared by the feed and the friend night screen.
enum FriendNightFormat {
    static func bac(_ value: Double) -> String {
        String(format: "%.3f", max(0, value))
    }

    /// "42m" or "3h 12m".
    static func duration(_ interval: TimeInterval) -> String {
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

/// The hub: the night card (start a night, or the camera and + Drink), the Live now row
/// of friends out tonight, my photos still on their way, then every photo from friends'
/// nights and mine, newest first. Friends' nights open from the Live now row; my own
/// from the night card.
struct FeedView: View {
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var appState: AppState
    /// Where the capture bar asks the night card for its camera or + Drink.
    @EnvironmentObject private var invitations: HubInvitationStore
    /// The photos, owned by SocialRootView.
    @ObservedObject var photoFeed: PhotoFeedStore
    /// Opens the same search destination as the toolbar magnifier.
    let onAddFriend: () -> Void
    /// True while this feed has its own thread sheet up, a night or profile pushed, or
    /// the night card's sheet or camera up, so SocialRootView knows a pushed thread
    /// can't present over it directly.
    @Binding var isCovered: Bool

    /// The photo whose comment sheet is up.
    @State private var thread: NightKey?
    /// That photo's poster, for the sheet's title and mention suggestions.
    @State private var threadOwnerName = ""
    /// The night pushed from the Live now row or a post's "● Live".
    @State private var openedNight: FeedItem?
    /// The friend whose profile was pushed by tapping a post's avatar or name.
    @State private var openedProfile: FriendProfile?
    /// The night card has its new-night sheet, + Drink sheet or camera up.
    @State private var hubCardCovered = false
    /// The night card is in view (`CaptureBar.cardVisibleThreshold`); once it isn't, the
    /// capture bar takes over its camera and + Drink.
    @State private var cardVisible = true
    /// The capture bar's height, for the room kept for it under the feed and above toasts.
    @State private var captureBarHeight = CaptureBar.estimatedHeight
    /// My posts being deleted: gone from here at once, before the listener confirms it.
    @State private var deleting: Set<String> = []
    /// Report and block, with the existing thanks and offer to block.
    @StateObject private var actions = FriendActionCoordinator()
    /// Any open reaction picker; closed by a scroll or a tap elsewhere in the feed.
    @ObservedObject private var pickerFocus = ReactionPickerFocus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The night card's scroll id.
    private static let hubCardID = "hubNightCard"

    /// The room under each part of the hub: the night card, then a little less under the
    /// Live now row, and the most between posts, so each photo stands on its own.
    private enum Rhythm {
        static let afterNightCard: CGFloat = 24
        static let afterLiveRow: CGFloat = 20
        static let betweenPosts: CGFloat = 28
        /// Above an empty state, on top of the room under whatever comes before it.
        static let aboveEmptyState: CGFloat = 28
    }

    init(photoFeed: PhotoFeedStore, isCovered: Binding<Bool>, onAddFriend: @escaping () -> Void) {
        self._photoFeed = ObservedObject(wrappedValue: photoFeed)
        self._isCovered = isCovered
        self.onAddFriend = onAddFriend
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let liveRow = PhotoFeedOrdering.liveRow(nights: friends.feed, now: now)
            // A photo shows exactly as long as its night does.
            let posts = photoFeed.items.filter { $0.night.expiresAt > now && !deleting.contains($0.id) }
            ScrollViewReader { proxy in
                ScrollView {
                    // No spacing of its own: each part keeps its own room under it (Rhythm).
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // Start a night, or once one is on: the camera and + Drink. The
                        // feed's top margin is part of it, so scrolling to it lands on the
                        // very top.
                        HubNightCard(
                            // Its photo invitation grows in the card's top half: bring the
                            // card fully into view if the feed was scrolled past it.
                            onDrinkLogged: { _ in
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                                    proxy.scrollTo(Self.hubCardID)
                                }
                            },
                            onCoveredChange: { hubCardCovered = $0 }
                        )
                        .onScrollVisibilityChange(threshold: CaptureBar.cardVisibleThreshold) { visible in
                            cardVisible = visible
                        }
                        .padding(.top, 12)
                        .padding(.bottom, Rhythm.afterNightCard)
                        .id(Self.hubCardID)
                        if !liveRow.isEmpty {
                            LiveNowRow(items: liveRow, now: now) { item in
                                openedNight = item
                            }
                            .padding(.bottom, Rhythm.afterLiveRow)
                        }
                        myPendingRows(now: now)
                        ForEach(posts) { item in
                            postCard(item, now: now)
                                .padding(.bottom, Rhythm.betweenPosts)
                        }
                        // Only once friends are known, so it never flashes up at a cold
                        // start before the friends list has loaded.
                        if friends.nightsKnown && friends.friends.isEmpty {
                            emptyFriends
                        } else if !posts.contains(where: { !$0.isMine }) {
                            if photoFeed.friendPhotosLoaded {
                                // Only once friends' nights and their photos have answered, so
                                // it never flashes up before the first photos arrive.
                                noFriendPhotos(proxy, showsCameraButton: showsGoToCamera(posts))
                            } else {
                                loadingPlaceholders
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    // While a night is on, the last post can scroll clear of the capture bar.
                    .padding(.bottom, 12 + captureBarRoom)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    // Only while a picker is open, so normal taps are untouched. Buttons and the
                    // reaction gestures inside the cards take precedence over this one.
                    .gesture(
                        TapGesture().onEnded { ReactionPickerFocus.dismiss(reduceMotion: reduceMotion) },
                        including: pickerFocus.isOpen ? .all : .subviews
                    )
                }
                .onScrollPhaseChange { _, phase in
                    if phase.isScrolling { ReactionPickerFocus.dismiss(reduceMotion: reduceMotion) }
                }
                // Social tapped again in the switch at the top.
                .onChange(of: appState.socialReselect) { _, _ in returnToTop(proxy) }
                // Pull to refresh: dead photo listeners attach again and waiting posts go.
                .refreshable {
                    await photoFeed.refresh()
                }
                // In thumb reach while the night card is scrolled away.
                .overlay(alignment: .bottom) {
                    captureBarLayer(proxy)
                }
            }
        }
        .navigationDestination(isPresented: openedNightBinding) {
            if let openedNight {
                FriendNightView(item: openedNight)
            }
        }
        .navigationDestination(isPresented: openedProfileBinding) {
            if let openedProfile {
                FriendProfileView(profile: openedProfile)
            }
        }
        .sheet(item: $thread) { key in
            NightThreadSheet(key: key, ownerName: threadOwnerName)
        }
        // "Posted · Undo" sits above the capture bar, never on it.
        .raisesToasts(by: captureBarHeight + CaptureBar.bottomMargin, active: showsCaptureBar)
        // A capture-bar tap the night card hasn't opened yet goes with Social or its night.
        .onChange(of: appState.selectedTab) { _, tab in
            if tab != .social { invitations.cancelPendingAction() }
        }
        .onChange(of: appState.activeEvent?.id) { _, id in invitations.nightChanged(to: id) }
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
        .onChange(of: openedProfile?.uid) { _, _ in reportCovered() }
        .onChange(of: hubCardCovered) { _, _ in reportCovered() }
        // The report and block alerts are presented too: a pushed thread can't land on them.
        .onChange(of: actions.blockTarget?.uid) { _, _ in reportCovered() }
        .onChange(of: actions.thanksTarget?.uid) { _, _ in reportCovered() }
        .onChange(of: actions.reportTarget?.uid) { _, _ in reportCovered() }
        .onChange(of: actions.removeTarget?.uid) { _, _ in reportCovered() }
    }

    /// Social tapped again: a night or profile pushed from here pops, an open reaction
    /// picker closes, and the feed goes back to its top, the night card with the camera.
    private func returnToTop(_ proxy: ScrollViewProxy) {
        openedNight = nil
        openedProfile = nil
        ReactionPickerFocus.dismiss(reduceMotion: reduceMotion)
        scrollToNightCard(proxy)
    }

    /// Scrolls the night card to the top of the feed; at once under Reduce Motion.
    private func scrollToNightCard(_ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
            proxy.scrollTo(Self.hubCardID, anchor: .top)
        }
    }

    /// The feed's own thread sheet, a night or profile pushed from it, the night card's sheet
    /// or camera, or a report or block alert is up.
    private var feedIsCovered: Bool {
        let alertUp = actions.blockTarget != nil || actions.thanksTarget != nil
            || actions.reportTarget != nil || actions.removeTarget != nil
        return thread != nil || openedNight != nil || openedProfile != nil || hubCardCovered || alertUp
    }

    private func reportCovered() {
        let covered = feedIsCovered
        if isCovered != covered { isCovered = covered }
    }

    // MARK: - Capture bar

    /// A night is running, the night card is out of view, and Social is on screen with
    /// nothing over the feed.
    private var showsCaptureBar: Bool {
        CaptureBar.shows(
            nightRunning: appState.activeEvent != nil,
            cardVisible: cardVisible,
            covered: feedIsCovered || appState.selectedTab != .social
        )
    }

    /// The room kept under the feed for the capture bar, for as long as a night is on, so
    /// the feed doesn't change length as the bar comes and goes.
    private var captureBarRoom: CGFloat {
        appState.activeEvent == nil ? 0 : captureBarHeight + CaptureBar.bottomMargin
    }

    /// VoiceOver's hint on the bar's camera: why the photo stays on the phone, if it does.
    private var captureCameraHint: String {
        guard let night = appState.activeEvent else { return "" }
        return PhotoPosting.spokenHint(isIncognito: night.isIncognito,
                                       hasUsername: appState.postingIdentity.mayPost)
    }

    private var captureBarTransition: AnyTransition {
        reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .bottom).combined(with: .opacity)
    }

    private var captureBarAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.82)
    }

    /// The capture bar while it shows, centred at the bottom above the home indicator. It
    /// slides up with a spring, or fades under Reduce Motion.
    private func captureBarLayer(_ proxy: ScrollViewProxy) -> some View {
        let shows = showsCaptureBar
        let hint = captureCameraHint
        return ZStack {
            if shows {
                HubCaptureBar(
                    cameraHint: hint,
                    onCamera: { captureTapped(.camera, proxy: proxy) },
                    onDrink: { captureTapped(.drink, proxy: proxy) }
                )
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                    captureBarHeight = height
                }
                .padding(.bottom, CaptureBar.bottomMargin)
                .transition(captureBarTransition)
            }
        }
        .animation(captureBarAnimation, value: shows)
    }

    /// The bar's camera or + Drink: the night card opens it, the one place that presents
    /// them, as the feed goes back up to it.
    private func captureTapped(_ action: HubCardAction, proxy: ScrollViewProxy) {
        guard let night = appState.activeEvent else { return }
        Haptics.shared.play(.light)
        ReactionPickerFocus.dismiss(reduceMotion: reduceMotion)
        invitations.requestAction(action, eventId: night.id)
        scrollToNightCard(proxy)
    }

    /// My photos on their way, newest first like the photos under them: a card each while
    /// posting, or after failing on the night still running; failures of nights that are
    /// over fold into one compact row.
    @ViewBuilder
    private func myPendingRows(now: Date) -> some View {
        let newestFirst: [QueuedPost] = Array(photoFeed.myPending.reversed())
        let split = PhotoFeedOrdering.splitPending(newestFirst, activeEventId: appState.activeEvent?.id, now: now)
        ForEach(split.cards) { queued in
            pendingCard(queued)
                .padding(.bottom, Rhythm.betweenPosts)
        }
        if !split.collapsed.isEmpty {
            FailedPostsRow(posts: split.collapsed)
                .padding(.bottom, Rhythm.betweenPosts)
        }
    }

    private func pendingCard(_ queued: QueuedPost) -> some View {
        PendingPostCard(
            post: queued,
            profile: friends.myProfile,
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

    /// No friends yet, the first thing a new account sees under its night card: what the
    /// hub is for, who sees what, and the way to start.
    private var emptyFriends: some View {
        VStack(spacing: 0) {
            emptyStateHeader(
                icon: "person.2.fill",
                title: "See your friends' nights",
                message: "Add friends to see their photos while they're out. Only friends ever see yours."
            )
            // Secondary, so it never competes with the night card's gold Start night.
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
    /// a blank under the night card.
    private var loadingPlaceholders: some View {
        VStack(alignment: .leading, spacing: Rhythm.betweenPosts) {
            PostSkeletonCard()
            PostSkeletonCard()
        }
        .padding(.bottom, Rhythm.betweenPosts)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading photos")
    }

    /// "Go to camera" under "No photos from friends yet": my night is on and posting, and has
    /// no photo of mine yet, on the feed or on its way.
    private func showsGoToCamera(_ posts: [PhotoFeedItem]) -> Bool {
        guard let night = appState.activeEvent else { return false }
        return NoFriendPhotos.showsCameraButton(
            nightId: night.id,
            nightStartedAtMs: SharedNight.ms(night.startTime),
            isIncognito: night.isIncognito,
            myPostNights: posts.filter(\.isMine).map(\.post.startedAt),
            pendingNights: photoFeed.myPending.map(\.eventId)
        )
    }

    /// Friends, but no photos from them yet (mine may be here). While my night is on and
    /// posting and has no photo yet, a way up to the night card's camera, so the first photo
    /// can be mine.
    private func noFriendPhotos(_ proxy: ScrollViewProxy, showsCameraButton: Bool) -> some View {
        VStack(spacing: 0) {
            emptyStateHeader(
                icon: "photo.on.rectangle.angled",
                title: "No photos from friends yet",
                message: "Your friends' photos show up here as their nights get going."
            )
            if showsCameraButton {
                Button {
                    Haptics.shared.play(.light)
                    scrollToNightCard(proxy)
                } label: {
                    // Not "Post a photo", the night card's camera: Voice Control names on one
                    // screen stay unique.
                    Text("Go to camera")
                }
                .buttonStyle(GoldOutlineButtonStyle())
                .accessibilityHint("Goes up to your night's camera")
                .padding(.top, 20)
            }
        }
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

/// The secondary button beside a gold-gradient primary one (the night card's Start night):
/// a gold outline capsule with gold text, at least 50 pt tall, like the hub's "+ Drink".
/// Dims and shrinks a touch when pressed, without the shrink under Reduce Motion.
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

/// The hub's "No photos from friends yet" state.
nonisolated enum NoFriendPhotos {
    /// Its "Go to camera": while my night is on and posting (not incognito), until that
    /// night has a photo of mine, posted (`myPostNights`, the `startedAt` of each of my
    /// photos on the feed) or on its way (`pendingNights`, the night of each one queued).
    static func showsCameraButton(nightId: String?, nightStartedAtMs: Int64, isIncognito: Bool,
                                  myPostNights: [Int64], pendingNights: [String]) -> Bool {
        guard let nightId, !isIncognito else { return false }
        return !myPostNights.contains(nightStartedAtMs) && !pendingNights.contains(nightId)
    }
}

// MARK: - Capture bar

/// When the hub's floating capture bar shows, and its measurements.
nonisolated enum CaptureBar {
    /// How much of the night card must be in the feed's view to count as on screen: about
    /// its bottom edge. Below that the bar shows; once the card is back over it, it goes.
    static let cardVisibleThreshold: Double = 0.1
    /// Between the bar and the home indicator.
    static let bottomMargin: CGFloat = 12
    /// The bar's height until it has been measured: its 48 pt shutter in a 6 pt inset.
    static let estimatedHeight: CGFloat = 60

    /// A night is running (incognito too: its camera still saves to the night), the night
    /// card is out of view, and nothing covers the feed.
    static func shows(nightRunning: Bool, cardVisible: Bool, covered: Bool) -> Bool {
        nightRunning && !cardVisible && !covered
    }
}

/// The hub's camera and + Drink in thumb reach while the night card is scrolled away: a
/// small shutter like the night card's camera and an outline + Drink, on a dark glass
/// capsule. The taps only ask; the night card opens them. Internal, not private, so the
/// screenshot tests can draw it.
struct HubCaptureBar: View {
    /// VoiceOver's hint on the shutter: why the photo stays on the phone, or empty.
    let cameraHint: String
    let onCamera: () -> Void
    let onDrink: () -> Void

    /// The night card's shutter, smaller: a gold disc, a small gap, a thin white ring,
    /// 48 pt across.
    private static let disc: CGFloat = 40
    private static let gap: CGFloat = 2
    private static let ring: CGFloat = 2
    /// Around the shutter, so it sits centred in the capsule's round end.
    private static let inset: CGFloat = 6

    var body: some View {
        HStack(spacing: 10) {
            shutter
            drinkButton
        }
        .padding(.leading, Self.inset)
        .padding(.trailing, Self.inset + 2)
        .padding(.vertical, Self.inset)
        .background { glass }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var shutter: some View {
        Button(action: onCamera) {
            Image(systemName: "camera.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: Self.disc, height: Self.disc)
                .background(AppColors.accent, in: Circle())
                .padding(Self.gap + Self.ring)
                .overlay {
                    Circle().strokeBorder(Color.white, lineWidth: Self.ring)
                }
                .contentShape(Circle())
        }
        .buttonStyle(HubCardPressStyle())
        // Not "Post a photo", the night card's name: Voice Control names stay unique.
        .accessibilityLabel("Take a photo")
        .accessibilityHint(cameraHint)
    }

    private var drinkButton: some View {
        Button(action: onDrink) {
            Text("+ Drink")
                .font(.headline)
                .foregroundStyle(AppColors.accent)
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .overlay {
                    Capsule().strokeBorder(AppColors.accent, lineWidth: 1.5)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel("Add a drink")
        // Voice Control: "Tap Drink" as well as the full label.
        .accessibilityInputLabels(["Drink", "Add a drink"])
    }

    /// Frosted glass with a dark tint, a faint edge and a soft shadow.
    private var glass: some View {
        ZStack {
            Capsule().fill(.ultraThinMaterial)
            Capsule().fill(Color.black.opacity(0.35))
            Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        }
        .compositingGroup()
        .shadow(color: Color.black.opacity(0.45), radius: 16, x: 0, y: 6)
    }
}
