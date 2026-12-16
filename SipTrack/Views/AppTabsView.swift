import Combine
import SwiftUI

/// The four tabs, each with its own navigation stack, kept alive side by side so each keeps
/// its place, over the bottom bar (`AppTabBarHost`). Social, Search and Settings are built the
/// first time they are chosen and kept after, so Social's listeners don't start for people
/// who never open it.
struct AppTabsView: View {
    @EnvironmentObject var appState: AppState
    @Environment(Router.self) private var router
    @EnvironmentObject var countryDetector: LocationCountryDetector
    /// Nights' stack. RootView holds it: it resets it when sign-in changes and puts the
    /// lock-screen camera's night on it.
    @Binding var path: NavigationPath
    /// The tabs built so far.
    @State private var visited: Set<AppTab> = []
    /// Changing one rebuilds that tab's stack, popping every screen pushed on it.
    @State private var searchStackID = UUID()
    @State private var settingsStackID = UUID()
    /// Search's and Settings' roots with nothing pushed over them.
    @State private var rootsShowing: Set<AppTab> = []

    var body: some View {
        ZStack {
            nights
                .tabLayer(.home, selected: router.selectedTab)
            if built(.social) {
                SocialRootView()
                    .tabLayer(.social, selected: router.selectedTab)
            }
            if built(.search) {
                search
                    .tabLayer(.search, selected: router.selectedTab)
            }
            if built(.settings) {
                settings
                    .tabLayer(.settings, selected: router.selectedTab)
            }
        }
        .appTabBar(onReselect: reselect, onCreateAccount: openCreateAccount)
        .onChange(of: router.selectedTab, initial: true) { _, tab in
            _ = visited.insert(tab)
        }
        // A tapped friend-request push: Search, which opens My friends (`SearchTabRoot`).
        // Also on the way in, for a tap that came before the tabs were on screen.
        .onChange(of: router.pendingOpenFriends, initial: true) { _, open in
            if open { router.selectedTab = .search }
        }
    }

    private func built(_ tab: AppTab) -> Bool {
        visited.contains(tab) || router.selectedTab == tab
    }

    private var nights: some View {
        NavigationStack(path: $path) {
            HomeView()
                .endsAboveAppTabBar()
                .task {
                    if appState.shouldAttemptCountryDetection {
                        countryDetector.requestOnce()
                    }
                }
                .navigationDestination(for: Route.self) { route in
                    RouteDestinationView(route: route)
                }
        }
        .onChange(of: router.pendingEventRoute) { _, route in
            guard let route else { return }
            // Read before switching: whether the link came from another tab.
            let fromAnotherTab = router.selectedTab != .home
            router.selectedTab = .home
            if RouteHost.replacesNightsStack(with: route, fromAnotherTab: fromAnotherTab) {
                var nightOnly = NavigationPath()
                nightOnly.append(route)
                if path != nightOnly { path = nightOnly }
            } else {
                path.append(route)
            }
            router.pendingEventRoute = nil
        }
    }

    private var search: some View {
        NavigationStack {
            SearchTabRoot()
                .endsAboveAppTabBar()
                .onAppear { _ = rootsShowing.insert(.search) }
                .onDisappear { _ = rootsShowing.remove(.search) }
        }
        .id(searchStackID)
    }

    private var settings: some View {
        NavigationStack {
            // Brings the Route table this stack has no other way to get; the night routes in
            // it open on Nights (`RouteHost`).
            SettingsView(registersRoutes: true)
                .liveNightPill()
                .endsAboveAppTabBar()
                .onAppear { _ = rootsShowing.insert(.settings) }
                .onDisappear { _ = rootsShowing.remove(.settings) }
        }
        .id(settingsStackID)
    }

    /// The tab on screen tapped again in the bar.
    private func reselect(_ tab: AppTab) {
        let atRoot: Bool
        switch tab {
        case .home: atRoot = path.isEmpty
        case .social: atRoot = true
        case .search, .settings: atRoot = rootsShowing.contains(tab)
        }
        switch AppTabReselect.action(for: tab, atRoot: atRoot) {
        case .feedToTop:
            router.socialReselect &+= 1
        case .popToRoot:
            popToRoot(tab)
        case .scrollToTop:
            // Search's and Settings' roots stay where they are.
            if tab == .home { router.nightsReselect &+= 1 }
        }
    }

    /// Signed out, the centre leads here: Create Account on Nights, whose signed-out root
    /// offers the same. Left alone when sign-up or sign-in is already up there.
    private func openCreateAccount() {
        router.selectedTab = .home
        if let next = AppTabBarAccountRoute.path(from: path) { path = next }
    }

    private func popToRoot(_ tab: AppTab) {
        switch tab {
        case .home: path = NavigationPath()
        case .social: router.socialReselect &+= 1
        case .search: searchStackID = UUID()
        case .settings: settingsStackID = UUID()
        }
    }
}

private extension View {
    /// One tab in the stack of tabs: seen, touched and read by VoiceOver only while chosen.
    func tabLayer(_ tab: AppTab, selected: AppTab) -> some View {
        opacity(selected == tab ? 1 : 0)
            .allowsHitTesting(selected == tab)
            .accessibilityHidden(selected != tab)
    }
}

// MARK: - Search tab

/// The Search tab's root: My friends at the top, the way in Social's toolbar used to have,
/// over the user search.
private struct SearchTabRoot: View {
    @EnvironmentObject var appState: AppState
    @Environment(Router.self) private var router
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var firebase: FirebaseManager
    @State private var showFriends = false

    private var stage: SearchTabStage {
        SearchTabStage.stage(signedIn: firebase.isSignedIn,
                             restoringSession: !firebase.isSignedIn && appState.currentUserId != nil,
                             profileLoaded: friends.profileLoaded,
                             hasUsername: friends.myProfile != nil)
    }

    var body: some View {
        Group {
            switch stage {
            case .search:
                VStack(spacing: 0) {
                    friendsRow
                    UserSearchView()
                }
            case .createAccount:
                SearchNeedsAccount()
            case .chooseUsername:
                // As on Social: a username first, then the search.
                ChooseUsernameView(mode: .create)
            }
        }
        .background(AppColors.background.ignoresSafeArea())
        .liveNightPill()
        .navigationDestination(isPresented: $showFriends) { MyFriendsView().endsAboveAppTabBar() }
        .modifier(RouteDestinations(isEnabled: true))
        .onAppear(perform: openFriendsIfRequested)
        .onChange(of: router.pendingOpenFriends) { _, _ in openFriendsIfRequested() }
    }

    private var friendsRow: some View {
        Button {
            showFriends = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppColors.accent)
                    .accessibilityHidden(true)
                Text("My friends")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                Spacer(minLength: 8)
                if friends.pendingCount > 0 {
                    Text("\(friends.pendingCount)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(AppColors.danger, in: Capsule())
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColors.textTertiary)
            }
            .padding(14)
            .background(AppColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(friendsLabel)
    }

    private var friendsLabel: String {
        switch friends.pendingCount {
        case 0: return "My friends"
        case 1: return "My friends, 1 friend request"
        default: return "My friends, \(friends.pendingCount) friend requests"
        }
    }

    private func openFriendsIfRequested() {
        guard router.pendingOpenFriends else { return }
        router.pendingOpenFriends = false
        showFriends = true
    }
}

/// Search signed out: what it is for and the way to an account, the buttons Nights' signed-out
/// screen has, pushed on Search's own stack (sign-in pops itself when done).
private struct SearchNeedsAccount: View {
    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 24)
            Image(systemName: "person.2.fill")
                .font(.system(size: 48))
                .foregroundStyle(AppColors.accent)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Find your friends")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(AppColors.text)
                Text("Create an account to search for friends and see their nights.")
                    .font(.system(size: 17))
                    .foregroundStyle(AppColors.textSecondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
            VStack(spacing: 12) {
                NavigationLink(value: Route.auth(signUp: true)) {
                    Text("Create Account")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(AppColors.accent, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                NavigationLink(value: Route.auth(signUp: false)) {
                    Text("Sign In")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(AppColors.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            Spacer(minLength: 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Host

extension View {
    /// The tab bar along the bottom of the tabs, and what its centre button opens.
    func appTabBar(onReselect: @escaping (AppTab) -> Void,
                   onCreateAccount: @escaping () -> Void) -> some View {
        modifier(AppTabBarHost(onReselect: onReselect, onCreateAccount: onCreateAccount))
    }
}

private extension AppState {
    /// What the bar's centre does now (`AppTabBarCenterTap`), with RootView's test for a
    /// session still being restored at launch.
    func centerTap(signedIn: Bool) -> AppTabBarCenterTap {
        AppTabBarCenterTap.action(signedIn: signedIn,
                                  restoringSession: !signedIn && currentUserId != nil,
                                  nightRunning: activeEvent != nil)
    }
}

/// Puts the bar in the bottom safe area and tells the pages where it starts, so each stops
/// above it (`endsAboveAppTabBar`) and scrolls under its glass. Presents the centre's camera
/// and New Night sheet from here, a view that stays while the bar hides, so hiding it never
/// takes them down. Toasts sit above the bar while it shows. The bar hides while a screen
/// asks (`hidesAppTabBar`) or the keyboard is up, at once, and comes back with a short slide.
struct AppTabBarHost: ViewModifier {
    let onReselect: (AppTab) -> Void
    /// The centre tapped while signed out (`AppTabBarCenterTap.createAccount`).
    let onCreateAccount: () -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(Router.self) private var router
    @EnvironmentObject private var firebase: FirebaseManager
    @ObservedObject private var visibility = AppTabBarVisibility.shared
    @ObservedObject private var keyboard = KeyboardPresence.shared
    @ObservedObject private var covers = AppTabBarCovers.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var shown = true
    /// Between the bar and the bottom of the safe area (`AppTabBarLayout.bottomMargin`).
    @State private var margin = AppTabBarLayout.bottomMargin(overHomeIndicator: false)
    /// Where the bar starts, for the pages under it (`endsAboveAppTabBar`).
    @State private var barTop: CGFloat?
    @State private var showCreateEvent = false
    /// Which night the open camera saves to.
    @State private var cameraRequest: CameraRequest?
    /// The sheet and the camera from appearing until their onDismiss has run, a moment after
    /// their binding clears: the centre opens nothing new while one is still on its way down,
    /// since a cover presented then can be dropped.
    @State private var unclosed: Set<AppTabBarCover> = []

    private var wantsBar: Bool {
        AppTabBarLayout.shows(hiddenByScreen: visibility.hiddenByScreen, keyboardUp: keyboard.isUp)
    }

    private var isCovering: Bool {
        showCreateEvent || cameraRequest != nil
    }

    /// Up or still on its way down, for screens elsewhere (`AppTabBarCovers`).
    private var coverUp: Bool {
        isCovering || !unclosed.isEmpty
    }

    func body(content: Content) -> some View {
        content
            .environment(\.appTabBarTop, shown ? barTop : nil)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                AppTabBarSlot(shown: shown, margin: margin, reduceMotion: reduceMotion,
                              onTap: tap, onCenter: centerTapped)
                    .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minY }) { barTop = $0 }
            }
            // Outside the inset, so it measures the screen's own safe area.
            .background { homeIndicatorProbe }
            // "Posted · Undo" and the rest sit above the bar.
            .raisesToasts(by: AppTabBarLayout.toastRoom(margin: margin), active: shown)
            .onChange(of: wantsBar, initial: true) { _, wants in
                updateShown(wants)
            }
            // Each counts from appearing until its onDismiss (`unclosed`).
            .sheet(isPresented: $showCreateEvent, onDismiss: { closed(.newNight) }) {
                // Started here, the night opens on Nights like anywhere else.
                CreateEventView()
                    .onAppear { opened(.newNight) }
            }
            .fullScreenCover(item: $cameraRequest, onDismiss: { closed(.camera) }) { request in
                AppTabBarCamera(request: request, onClose: { cameraRequest = nil })
                    .environmentObject(appState)
                    .onAppear { opened(.camera) }
            }
            // A close SwiftUI never reports mustn't block the centre for good: well past any
            // dismissal, let go.
            .task(id: isCovering) {
                guard !isCovering, !unclosed.isEmpty else { return }
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, !isCovering else { return }
                unclosed.removeAll()
            }
            // The camera closes with its night.
            .onChange(of: appState.activeEvent?.id) { _, id in
                if let request = cameraRequest, request.eventId != id { cameraRequest = nil }
            }
            .onChange(of: coverUp, initial: true) { _, up in
                covers.report(up: up)
            }
            // Social asks, for a tapped activity push (`openPendingActivity`).
            .onReceive(covers.$closeRequests.dropFirst()) { _ in closeCovers() }
            // A friend link shows on Social, which waits for these to go
            // (`friendLinkBinding`). Nothing clears the link in the same update, so this
            // sees it, unlike an activity push, which Social takes at once.
            .onChange(of: router.pendingFriendLink) { _, link in
                if link != nil { closeCovers() }
            }
    }

    /// Something that must show has arrived: the sheet and the camera go. Each still counts
    /// as up until its onDismiss (`coverUp`).
    private func closeCovers() {
        if showCreateEvent { showCreateEvent = false }
        if cameraRequest != nil { cameraRequest = nil }
    }

    /// Gone at once, so it never rides up with the keyboard or lingers over the night screen;
    /// back with a short slide, or a fade under Reduce Motion.
    private func updateShown(_ wants: Bool) {
        guard wants != shown else { return }
        if wants {
            let animation: Animation = reduceMotion
                ? .easeOut(duration: 0.2)
                : .spring(response: 0.35, dampingFraction: 0.85)
            withAnimation(animation) { shown = true }
        } else {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { shown = false }
        }
    }

    /// Reaches down into the safe area under the bar: any room there is a home indicator's.
    private var homeIndicatorProbe: some View {
        Color.clear
            .ignoresSafeArea(.container, edges: .bottom)
            .onGeometryChange(for: Bool.self, of: { $0.safeAreaInsets.bottom > 0 }) { overIndicator in
                margin = AppTabBarLayout.bottomMargin(overHomeIndicator: overIndicator)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func tap(_ tab: AppTab) {
        switch AppTabTap.action(tapped: tab, selected: router.selectedTab) {
        case .select:
            Haptics.shared.play(.selection)
            router.selectedTab = tab
        case .reselect:
            Haptics.shared.play(.light)
            onReselect(tab)
        }
    }

    /// The camera on the running night, the New Night sheet, or signed out Create Account.
    private func centerTapped() {
        guard !isCovering, unclosed.isEmpty else { return }
        switch appState.centerTap(signedIn: firebase.isSignedIn) {
        case .camera:
            guard let night = appState.activeEvent else { return }
            Haptics.shared.play(.light)
            cameraRequest = CameraRequest(eventId: night.id)
        case .newNight:
            Haptics.shared.play(.light)
            showCreateEvent = true
        case .createAccount:
            Haptics.shared.play(.light)
            onCreateAccount()
        case .waitForSession:
            return
        }
    }

    private func opened(_ cover: AppTabBarCover) {
        unclosed.insert(cover)
    }

    /// The sheet or the camera has fully gone.
    private func closed(_ cover: AppTabBarCover) {
        unclosed.remove(cover)
    }
}

/// The centre's new-night sheet and camera.
private nonisolated enum AppTabBarCover: Hashable {
    case newNight, camera
}

/// The bar fed from the app's state, or nothing while hidden.
private struct AppTabBarSlot: View {
    @EnvironmentObject var appState: AppState
    @Environment(Router.self) private var router
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var activity: ActivityStore
    @EnvironmentObject var firebase: FirebaseManager
    let shown: Bool
    let margin: CGFloat
    let reduceMotion: Bool
    let onTap: (AppTab) -> Void
    let onCenter: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if shown {
                AppTabBar(
                    selected: router.selectedTab,
                    nightRunning: appState.activeEvent != nil,
                    profile: friends.myProfile,
                    unseenActivity: activity.unseenCount,
                    friendsOut: friends.liveCount > 0,
                    nudgesPhoto: nudgesPhoto,
                    centerHint: centerHint,
                    onTap: onTap,
                    onCenter: onCenter
                )
                .padding(.bottom, margin)
                .transition(barTransition)
            }
        }
        .frame(maxWidth: .infinity)
        // Pages scroll under the bar. They fade out just above it and only the background
        // shows through its glass, so a row half under the bar never reads as a second
        // bar. The fade counts as safe area too, so a page's end scrolls clear of it.
        .padding(.top, shown ? AppTabBarLayout.fadeHeight : 0)
        .background {
            if shown {
                AppTabBarBackdrop()
                    .transition(.opacity)
            }
        }
    }

    private var barTransition: AnyTransition {
        reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .bottom).combined(with: .opacity)
    }

    /// A gold ring round the camera for a while after a drink (`PhotoNudge`), where the photo
    /// would post.
    private var nudgesPhoto: Bool {
        guard let night = appState.activeEvent, let nudge = appState.photoNudge else { return false }
        return nudge.shows(on: night.id, at: Date()) && !night.isIncognito && appState.postingIdentity.mayPost
    }

    private var centerHint: String {
        switch appState.centerTap(signedIn: firebase.isSignedIn) {
        case .camera:
            guard let night = appState.activeEvent else { return "" }
            return AppTabBarCenter.cameraHint(isIncognito: night.isIncognito,
                                              hasUsername: appState.postingIdentity.mayPost)
        case .createAccount:
            return AppTabBarCenterTap.createAccountHint
        case .newNight, .waitForSession:
            return ""
        }
    }
}

/// Under the bar: the page's background, fading in over `AppTabBarLayout.fadeHeight` above
/// it and running down under the home indicator. Touches go through to the page.
private struct AppTabBarBackdrop: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [AppColors.background.opacity(0), AppColors.background],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: AppTabBarLayout.fadeHeight)
            AppColors.background
        }
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The centre's camera. Only the running night: one that has ended (from the watch, say) or
/// been deleted takes no more photos.
private struct AppTabBarCamera: View {
    @EnvironmentObject var appState: AppState
    let request: CameraRequest
    let onClose: () -> Void

    var body: some View {
        if let event = appState.activeEvent, event.id == request.eventId {
            // Posts from its own preview, then closes.
            NightCameraView(event: event, onClose: onClose)
        } else {
            // The night is over or gone: nothing to take a photo for.
            NightGoneCover()
        }
    }
}
