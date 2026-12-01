import SwiftUI

/// The Social tab: pick a username first, then the friends feed.
struct SocialRootView: View {
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var firebase: FirebaseManager
    /// The one-time "Add your number" ask (see `promptForPhoneIfNeeded`).
    @State private var showPhonePrompt = false
    @State private var showSearch = false
    @State private var showFriends = false
    @State private var showProfile = false
    /// FeedView's own thread sheet, pushed night or pushed profile is up.
    @State private var feedCovered = false
    /// The night a tapped push opened, presented over the feed.
    @State private var pushedThread: NightKey?
    @State private var pushedThreadOwnerName = ""
    /// Waits for the stack to reset before presenting `pushedThread`; replaced and
    /// cancelled by every newer push, so an older one can never land last.
    @State private var pushedThreadTask: Task<Void, Never>?
    /// Holds a friend link back while the phone prompt animates away (see
    /// `holdFriendLinkWhilePromptCloses`).
    @State private var friendLinkTask: Task<Void, Never>?
    /// Changing this rebuilds the navigation stack: every pushed screen pops and
    /// every sheet presented inside it closes.
    @State private var stackID = UUID()
    /// The screen kept while the floating control on the connecting or choose-username
    /// screen has its new-night sheet or camera up, so the profile landing never tears them
    /// down mid-use. Cleared once they have fully closed (their onDismiss has run), not as
    /// they start to.
    @State private var heldStage: RootStage?
    /// The screen kept while the account is being deleted from Settings pushed here (see
    /// `FirebaseManager.isDeletingAccount`), so the Account page stays to show how it went.
    @State private var deletionHeldStage: RootStage?
    /// The room the floating control takes at the bottom of the connecting or
    /// choose-username screen, kept under their scroll.
    @State private var interimControlRoom = HubPostControl.estimatedHeight + HubPostControl.bottomMargin
    /// Photos posted to every night FriendsStore shows; follows FriendsStore once started.
    @StateObject private var photoFeed = PhotoFeedStore()

    /// Which of Social's root screens shows.
    private enum RootStage {
        /// Before the first profile snapshot (offline at a cold start, say): a missing
        /// profile is not "no username" yet.
        case connecting
        case chooseUsername
        case feed
    }

    private var liveStage: RootStage {
        guard friends.profileLoaded else { return .connecting }
        return friends.myProfile == nil ? .chooseUsername : .feed
    }

    private var stage: RootStage { heldStage ?? deletionHeldStage ?? liveStage }

    var body: some View {
        NavigationStack {
            Group {
            switch stage {
            case .connecting:
                connecting
            case .chooseUsername:
                // The camera only while a night runs: without a username nothing posts, so
                // there is no "Start a night" here.
                ChooseUsernameView(mode: .create, bottomRoom: usernameControlShown ? interimControlRoom : 0)
                    .overlay(alignment: .bottom) {
                        interimPostControl(shown: usernameControlShown)
                            // Stays down behind the keyboard while the username is typed.
                            .ignoresSafeArea(.keyboard, edges: .bottom)
                    }
            case .feed:
                feed
                    .sheet(isPresented: friendLinkBinding) {
                        if let name = appState.pendingFriendLink {
                            FriendLinkSheet(username: name)
                        }
                    }
                    .sheet(item: $pushedThread) { key in
                        NightThreadSheet(key: key, ownerName: pushedThreadOwnerName)
                    }
                    // Any way it closes counts as answered, a swipe down included.
                    .sheet(isPresented: $showPhonePrompt, onDismiss: { markPhonePromptAnswered() }) {
                        AddPhoneView { added in
                            markPhonePromptAnswered()
                            showPhonePrompt = false
                            if added { friends.clearContactCache() }
                        }
                    }
                    // A tapped reaction/comment push. Only here on the feed, so someone
                    // still choosing a username gets the sheet right after.
                    .onAppear(perform: openPendingThread)
                    .onChange(of: appState.pendingThread) { _, _ in openPendingThread() }
                    // A friend link while the phone prompt is up: close the prompt (that
                    // counts as answered) and present the link once it has gone, so the
                    // two sheets never collide. The hold starts here too, in the same
                    // update, so the render that sees the prompt closing doesn't
                    // already present the link.
                    .onChange(of: appState.pendingFriendLink) { _, name in
                        guard name != nil, showPhonePrompt else { return }
                        markPhonePromptAnswered()
                        holdFriendLinkWhilePromptCloses()
                        showPhonePrompt = false
                    }
                    // However the prompt closes ("Not now", a finished add, a swipe, the
                    // link above), a link arriving while it animates away waits for it.
                    .onChange(of: showPhonePrompt) { _, up in
                        if !up { holdFriendLinkWhilePromptCloses() }
                    }
                    // Once per appearance: re-read the number first, so one added
                    // on another phone isn't asked for again here.
                    .task {
                        await firebase.refreshPhoneNumber()
                        guard !Task.isCancelled else { return }
                        promptForPhoneIfNeeded()
                    }
            }
            }
            // On every Social root state, choosing a username included, so there is
            // always a way back to Nights.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { AppTabSwitcher() }
            }
        }
        .id(stackID)
        // The delete removes the profile before it returns; without this the stage flips
        // to "Choose a username" and takes Settings and the Account page with it.
        .onChange(of: firebase.isDeletingAccount) { _, deleting in
            deletionHeldStage = deleting ? stage : nil
        }
        // Once; later calls are ignored.
        .onAppear { photoFeed.start(friends: friends) }
        // For the launch logo, which waits for the feed's first answer.
        .onChange(of: photoFeed.friendPhotosLoaded, initial: true) { _, loaded in
            LaunchFeedState.shared.report(friendPhotosLoaded: loaded)
        }
        .modifier(PhotoRejectionNotice())
    }

    /// Before the profile has loaded: "Connecting…" over two posts still loading, never a
    /// bare spinner or a blank, with the hub's floating control (tracking needs no social
    /// profile), so the hub looks like itself while it connects and a night can be started
    /// and a photo taken offline.
    private var connecting: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            ScrollView {
                // The feed's own spacing: 28 pt between posts.
                VStack(alignment: .leading, spacing: 0) {
                    Text("Connecting…")
                        .font(.caption)
                        .foregroundStyle(AppColors.textSecondary)
                        .padding(.bottom, 8)
                    PostSkeletonCard()
                        .padding(.bottom, 28)
                    PostSkeletonCard()
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 12 + interimControlRoom)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay(alignment: .bottom) {
                interimPostControl(shown: true)
            }
        }
    }

    /// The camera over the username form while a night is running, so it is reachable from
    /// the launch screen.
    private var usernameControlShown: Bool {
        appState.activeEvent != nil
    }

    /// The hub's floating control on the connecting and choose-username screens. The feed has
    /// its own; while this one's sheet or camera is up or still closing, the screen it is on
    /// stays (`heldStage`), even if the night ends meanwhile.
    private func interimPostControl(shown: Bool) -> some View {
        HubPostControl(
            isShown: shown && appState.selectedTab == .social,
            room: $interimControlRoom,
            onCoveredChange: { covered in heldStage = covered ? stage : nil }
        )
    }

    /// Attached to the feed only, so a user still choosing a username sees the sheet after.
    /// Held back while the phone prompt is up or still closing.
    private var friendLinkBinding: Binding<Bool> {
        Binding(
            get: { appState.pendingFriendLink != nil && !showPhonePrompt && friendLinkTask == nil },
            set: { if !$0 { appState.pendingFriendLink = nil } }
        )
    }

    /// Opens a pushed night directly over the feed. When anything covers the feed (a
    /// pushed screen, the friend-link sheet, the feed's own thread sheet or pushed
    /// night, or an earlier pushed thread) the stack is reset to the bare feed first
    /// and the sheet follows once that has settled.
    private func openPendingThread() {
        guard let key = appState.pendingThread else { return }
        appState.pendingThread = nil
        // Also here: if this runs before RootView's handler, that one sees nil.
        appState.selectedTab = .social
        let name = ownerName(for: key.owner)
        // An earlier open still waiting means the reset it started may still be
        // animating; a friend link still waiting means the phone prompt is.
        let wasWaiting = pushedThreadTask != nil || friendLinkTask != nil
        pushedThreadTask?.cancel()
        pushedThreadTask = nil
        friendLinkTask?.cancel()
        friendLinkTask = nil

        let covered = wasWaiting || showSearch || showFriends || showProfile || feedCovered
            || appState.pendingFriendLink != nil || pushedThread != nil || showPhonePrompt
        guard covered else {
            pushedThreadOwnerName = name
            pushedThread = key
            return
        }
        showSearch = false
        showFriends = false
        showProfile = false
        feedCovered = false
        pushedThread = nil
        showPhonePrompt = false
        appState.pendingFriendLink = nil
        stackID = UUID()
        pushedThreadTask = Task {
            // Let the dismissals finish, or the new sheet is dropped.
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, appState.selectedTab == .social,
                  friends.myProfile != nil else { return }
            pushedThreadOwnerName = name
            pushedThread = key
            pushedThreadTask = nil
        }
    }

    /// Asks people who had a username before phone numbers existed, once per account
    /// on this phone. Checked when the feed appears, never polled, and skipped while
    /// a pushed thread or a friend link is showing or on its way, so it never stacks
    /// on them. Also skipped while Social is hidden behind Home: the feed can first
    /// appear there when the profile finishes loading after a tab switch.
    private func promptForPhoneIfNeeded() {
        guard appState.selectedTab == .social, !showPhonePrompt,
              appState.pendingThread == nil, pushedThread == nil, pushedThreadTask == nil,
              appState.pendingFriendLink == nil,
              !showSearch, !showFriends, !showProfile, !feedCovered,
              let uid = firebase.currentUserId() else { return }
        if PhonePrompt.shouldPrompt(hasPhone: firebase.phoneNumber != nil,
                                    hasUsername: friends.myProfile != nil,
                                    dismissed: PhonePrompt.isDismissed(uid: uid)) {
            showPhonePrompt = true
        }
    }

    /// Keeps `friendLinkBinding` false until the closing phone prompt has gone;
    /// restarted by every close.
    private func holdFriendLinkWhilePromptCloses() {
        friendLinkTask?.cancel()
        friendLinkTask = Task {
            // Let the dismissal finish, or the new sheet is dropped.
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            friendLinkTask = nil
        }
    }

    private func markPhonePromptAnswered() {
        guard let uid = firebase.currentUserId() else { return }
        PhonePrompt.markDismissed(uid: uid)
    }

    /// "" when the owner is neither me nor a loaded friend; the sheet copes.
    private func ownerName(for uid: String) -> String {
        if let me = friends.myProfile, me.uid == uid { return me.username }
        return friends.friends.first { $0.uid == uid }?.username ?? ""
    }

    private var feed: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            VStack(spacing: 0) {
                if friends.incoming.count > 0 {
                    Button {
                        showFriends = true
                    } label: {
                        HStack {
                            Text(friends.incoming.count == 1 ? "1 friend request" : "\(friends.incoming.count) friend requests")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(AppColors.text)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppColors.textTertiary)
                        }
                        .padding(14)
                        .background(AppColors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    }
                    .buttonStyle(.plain)
                }
                FeedView(photoFeed: photoFeed, isCovered: $feedCovered, onAddFriend: { showSearch = true })
            }
        }
        // State-driven rather than value-less NavigationLinks, so a pushed thread can
        // pop every one of them (and whatever they pushed) by clearing these.
        .navigationDestination(isPresented: $showSearch) { searchDestination }
        .navigationDestination(isPresented: $showFriends) { MyFriendsView() }
        .navigationDestination(isPresented: $showProfile) { SettingsView(registersRoutes: true) }
        .onAppear(perform: openFriendsIfRequested)
        .onChange(of: appState.pendingOpenFriends) { _, _ in openFriendsIfRequested() }
        .navigationTitle("Social")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel("Find friends")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showProfile = true
                } label: {
                    if let me = friends.myProfile {
                        AvatarView(profile: me, size: 30)
                    } else {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 24))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
            }
        }
    }

    private func openFriendsIfRequested() {
        guard appState.pendingOpenFriends else { return }
        appState.pendingOpenFriends = false
        showFriends = true
    }

    // One destination for the toolbar magnifier and the empty-state button.
    @ViewBuilder private var searchDestination: some View {
        UserSearchView()
    }
}

/// A toast once for each photo the server turned down for good: "That's the photo limit for
/// this night." or "This night is over." in the server's words, "That photo can't be
/// posted." for anything else (SafeSearch, say), then clears it. A toast, never a notice,
/// so it can't take the place of a notice already up (a safety warning above all). A
/// modifier of its own so SocialRootView isn't rebuilt whenever the photo queue changes.
private struct PhotoRejectionNotice: ViewModifier {
    @ObservedObject private var posts = PhotoPostCenter.shared

    func body(content: Content) -> some View {
        content
            // One turned down before this view existed is still owed.
            .onAppear { announce() }
            .onChange(of: posts.lastRejection) { _, _ in announce() }
    }

    private func announce() {
        guard let rejection = posts.lastRejection else { return }
        posts.lastRejection = nil
        let title = rejection.title.hasSuffix(".") ? rejection.title : rejection.title + "."
        ToastCenter.shared.show(Toast(
            icon: "exclamationmark.triangle.fill",
            tone: .danger,
            message: "\(title) It's still saved in your night."
        ))
    }
}
