import SwiftUI

/// Which of Social's root screens shows. Pure, so the order is tested.
nonisolated enum SocialRootStage: Equatable {
    /// "Not now" on the welcome: what an account brings, and the way to make one. Never
    /// "Connecting…": signed out, there is nothing to connect to.
    case signedOut
    /// Before the first profile snapshot (offline at a cold start, say): a missing
    /// profile is not "no username" yet.
    case connecting
    /// The profile listener failed, or no answer came in time: says so, with Try again,
    /// while FriendsStore keeps trying.
    case couldNotConnect
    case chooseUsername
    case feed

    static func pick(signedIn: Bool, profileLoaded: Bool, profileFailed: Bool,
                     hasUsername: Bool) -> SocialRootStage {
        guard signedIn else { return .signedOut }
        guard profileLoaded else { return profileFailed ? .couldNotConnect : .connecting }
        return hasUsername ? .feed : .chooseUsername
    }
}

/// The Social tab: pick a username first, then the friends feed.
struct SocialRootView: View {
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var firebase: FirebaseManager
    @EnvironmentObject var activity: ActivityStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The bar's New Night sheet or camera, presented outside this stack, so resetting
    /// `stackID` doesn't close them: counted as covering the feed, and closed for a pushed
    /// thread (`openPendingThread`). The bar closes them itself for a friend link.
    @ObservedObject private var barCovers = AppTabBarCovers.shared
    /// The one-time "Add your number" ask (see `promptForPhoneIfNeeded`).
    @State private var showPhonePrompt = false
    /// User search from the feed's "no friends yet" button; the Search tab has its own.
    @State private var showSearch = false
    @State private var showFriends = false
    /// The bell's list (`ActivityView`) is pushed.
    @State private var showsActivity = false
    /// A request push's sender, for the list to bring their request into view.
    @State private var highlightRequest: String?
    /// FeedView's own thread sheet, pushed night or pushed profile is up.
    @State private var feedCovered = false
    /// A night or profile is pushed from FeedView (its sheet and alerts don't count).
    @State private var feedPushed = false
    /// The photo a tapped push opened, presented over the feed.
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
    /// The screen kept while the account is being deleted (see
    /// `FirebaseManager.isDeletingAccount`), so the profile going first doesn't flip Social to
    /// "Choose a username" before the delete has finished.
    @State private var deletionHeldStage: SocialRootStage?
    /// Photos posted to every night FriendsStore shows; follows FriendsStore once started.
    @StateObject private var photoFeed = PhotoFeedStore()

    private var liveStage: SocialRootStage {
        SocialRootStage.pick(signedIn: firebase.isSignedIn, profileLoaded: friends.profileLoaded,
                             profileFailed: friends.profileFailed, hasUsername: friends.myProfile != nil)
    }

    private var stage: SocialRootStage { deletionHeldStage ?? liveStage }

    /// A screen is pushed on Social's stack, over its root.
    private var stackPushed: Bool {
        showSearch || showFriends || showsActivity || feedPushed
    }

    /// The bell goes only at the root of Social: on the feed, with nothing pushed over it.
    private var bellAtRoot: Bool {
        stage == .feed && !stackPushed
    }

    var body: some View {
        NavigationStack {
            Group {
            switch stage {
            case .signedOut:
                signedOut
            case .connecting:
                connecting
            case .couldNotConnect:
                couldNotConnect
            case .chooseUsername:
                ChooseUsernameView(mode: .create)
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
            .navigationBarTitleDisplayMode(.inline)
            // On every Social root state, above the feed's Live now row, with the bell
            // beside it at the root.
            .liveNightPill(bellAction: bellAtRoot ? { showsActivity = true } : nil)
            // The bell's row comes and goes as a screen is pushed and popped: the feed
            // slides with it rather than jumping, and moves at once under Reduce Motion.
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: stackPushed)
            .endsAboveAppTabBar()
        }
        .id(stackID)
        // The list has closed, however it went: a stack reset under a photo or profile
        // pushed from it included, where its own onDisappear doesn't run again.
        .onChange(of: showsActivity) { _, shown in
            if !shown {
                activity.endViewing()
                highlightRequest = nil
            }
        }
        // The tabs stay alive side by side, so the list never disappears on a tab switch:
        // away from Social its counts run again, and back on it what came in meanwhile is new.
        .onChange(of: appState.selectedTab) { old, new in
            guard showsActivity, (old == .social) != (new == .social) else { return }
            if new == .social {
                activity.beginViewing()
            } else {
                activity.endViewing()
            }
        }
        // The delete removes the profile before it returns; without this the stage flips
        // to "Choose a username" mid-delete.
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
    /// bare spinner or a blank, so the hub looks like itself while it connects. The bar's
    /// centre still starts a night or takes a photo offline: tracking needs no social profile.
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
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // Nothing in the navigation bar: the content starts under the status bar.
        .toolbar(.hidden, for: .navigationBar)
    }

    /// Signed out after "Not now" on the welcome: what an account brings here, and the two
    /// ways in. Tracking a night needs an account too, so the bar's centre asks the same.
    private var signedOut: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 24) {
                    Image(systemName: "person.2.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(AppColors.accent)
                        .accessibilityHidden(true)
                    VStack(spacing: 8) {
                        Text("Your friends' nights")
                            .font(.title2.bold())
                            .foregroundStyle(AppColors.text)
                        Text("Create an account to track your nights, post photos from them and see your friends'.")
                            .font(.body)
                            .foregroundStyle(AppColors.textSecondary)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    VStack(spacing: 12) {
                        NavigationLink {
                            AuthView(startOnSignUp: true)
                                .endsAboveAppTabBar()
                        } label: {
                            Text("Create Account")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(AppColors.accent, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        NavigationLink {
                            AuthView(startOnSignUp: false)
                                .endsAboveAppTabBar()
                        } label: {
                            Text("Sign In")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(AppColors.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 72)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Social")
        .toolbar(.hidden, for: .navigationBar)
    }

    /// The profile listener failed, or nothing came back in time: said plainly, with a way
    /// to try again. FriendsStore keeps trying by itself, and coming back to the app
    /// tries too; the first answer replaces this with the feed or the username form.
    private var couldNotConnect: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 44))
                    .foregroundStyle(AppColors.textSecondary)
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("Couldn't connect")
                        .font(.title2.bold())
                        .foregroundStyle(AppColors.text)
                    Text("Check your connection. We'll keep trying, and you can still track a night meanwhile.")
                        .font(.body)
                        .foregroundStyle(AppColors.textSecondary)
                }
                .multilineTextAlignment(.center)
                Button {
                    friends.retryProfileConnection()
                } label: {
                    Text("Try Again")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(AppColors.accent, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    /// Attached to the feed only, so a user still choosing a username sees the sheet after.
    /// Held back while the phone prompt, or the bar's sheet or camera, is up or still closing.
    private var friendLinkBinding: Binding<Bool> {
        Binding(
            get: {
                appState.pendingFriendLink != nil && !showPhonePrompt && friendLinkTask == nil
                    && !barCovers.up
            },
            set: { if !$0 { appState.pendingFriendLink = nil } }
        )
    }

    /// Opens a pushed photo's comments directly over the feed. When anything covers the feed (a
    /// pushed screen, the friend-link sheet, the feed's own thread sheet or pushed
    /// night, an earlier pushed thread, or the bar's sheet or camera) the stack is reset
    /// to the bare feed first, the bar's covers close, and the sheet follows once that
    /// has settled.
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

        let covered = wasWaiting || showSearch || showFriends || feedCovered
            || appState.pendingFriendLink != nil || pushedThread != nil || showPhonePrompt
            || barCovers.up
        guard covered else {
            pushedThreadOwnerName = name
            pushedThread = key
            return
        }
        showSearch = false
        showFriends = false
        feedCovered = false
        feedPushed = false
        pushedThread = nil
        showPhonePrompt = false
        appState.pendingFriendLink = nil
        stackID = UUID()
        barCovers.closeAll()
        pushedThreadTask = Task {
            // Let the dismissals finish, or the new sheet is dropped.
            try? await Task.sleep(for: .milliseconds(650))
            // The bar's camera can take longer to go: wait for its onDismiss, within reason.
            var waits = 0
            while barCovers.up, waits < 20, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                waits += 1
            }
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
              !showSearch, !showFriends, !showsActivity, !feedCovered, !barCovers.up,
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
                FeedView(photoFeed: photoFeed, isCovered: $feedCovered, isPushed: $feedPushed,
                         onAddFriend: { showSearch = true })
            }
        }
        // State-driven rather than value-less NavigationLinks, so a pushed thread can
        // pop every one of them (and whatever they pushed) by clearing these.
        .navigationDestination(isPresented: $showSearch) { UserSearchView().endsAboveAppTabBar() }
        .navigationDestination(isPresented: $showFriends) { MyFriendsView().endsAboveAppTabBar() }
        // The bell's list keeps clear of the tab bar itself.
        .navigationDestination(isPresented: $showsActivity) {
            ActivityView(highlightRequestFrom: highlightRequest, photoFeed: photoFeed)
        }
        // Social tapped again in the bar: these pop too, as the feed goes back to its top.
        .onChange(of: appState.socialReselect) { _, _ in
            showSearch = false
            showFriends = false
        }
        // The back button's title on pushed screens. The bar itself is hidden here, so the
        // Live now row is the first thing on screen.
        .navigationTitle("Social")
        .toolbar(.hidden, for: .navigationBar)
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
