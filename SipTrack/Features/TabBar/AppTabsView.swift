import SwiftUI

/// The four tabs, each with its own navigation stack, kept alive side by side so each keeps
/// its place, over the bottom bar (`AppTabBarHost`). Social, Search and Settings are built the
/// first time they are chosen and kept after, so Social's listeners don't start for people
/// who never open it.
struct AppTabsView: View {
    @Environment(SessionStore.self) private var session
    @Environment(ProfileStore.self) private var profileStore
    @Environment(Router.self) private var router
    @EnvironmentObject var countryDetector: LocationCountryDetector
    @EnvironmentObject private var barCovers: AppTabBarCovers
    @EnvironmentObject private var launch: LaunchFeedState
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
                SocialRootScreen(host: SocialTabHost(
                    barCovers: barCovers, friendPhotosLoaded: { [launch] in launch.report(friendPhotosLoaded: $0) }))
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
        .modifier(AppTabBarHost(onReselect: reselect, onCreateAccount: openCreateAccount))
        .onChange(of: router.selectedTab, initial: true) { _, tab in
            _ = visited.insert(tab)
        }
        // A tapped friends push: Search, where Friends pushes the full list (`FriendsScreen`).
        // The Router chose the tab already; again on the way in, for a tap that came before
        // the tabs were on screen.
        .onChange(of: router.pendingOpenFriends, initial: true) { _, open in
            if open { router.selectedTab = .search }
        }
        // The feed's requests banner: Friends itself at its top, whatever Search had pushed.
        .onChange(of: router.friendsToTop) { _, _ in
            searchStackID = UUID()
        }
    }

    private func built(_ tab: AppTab) -> Bool {
        visited.contains(tab) || router.selectedTab == tab
    }

    private var nights: some View {
        NavigationStack(path: $path) {
            NightsScreen()
                .endsAboveAppTabBar()
                .task {
                    if profileStore.shouldAttemptCountryDetection(signedIn: session.currentUserId != nil) {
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
                if path != NavigationPath(route) { path = NavigationPath(route) }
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
        let atRoot = switch tab {
        case .home: path.isEmpty
        case .social: true
        case .search, .settings: rootsShowing.contains(tab)
        }
        switch (AppTabReselect.action(for: tab, atRoot: atRoot), tab) {
        case (.feedToTop, _), (.popToRoot, .social): router.socialReselect &+= 1
        case (.popToRoot, .home): path = NavigationPath()
        case (.popToRoot, .search): searchStackID = UUID()
        case (.popToRoot, .settings): settingsStackID = UUID()
        case (.scrollToTop, .home): router.nightsReselect &+= 1
        // Search's and Settings' roots stay where they are.
        case (.scrollToTop, _): break
        }
    }

    /// Signed out, the centre leads here: Create Account on Nights, whose signed-out root
    /// offers the same. Left alone when sign-up or sign-in is already up there.
    private func openCreateAccount() {
        router.selectedTab = .home
        if let next = AppTabBarAccountRoute.path(from: path) { path = next }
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

/// The Search tab's root: Friends, once there is an account with a username.
private struct SearchTabRoot: View {
    @Environment(SessionStore.self) private var session
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var firebase: FirebaseManager

    private var stage: SearchTabStage {
        SearchTabStage.stage(signedIn: firebase.isSignedIn,
                             restoringSession: !firebase.isSignedIn && session.currentUserId != nil,
                             profileLoaded: friends.profileLoaded,
                             hasUsername: friends.myProfile != nil)
    }

    var body: some View {
        Group {
            switch stage {
            case .search:
                FriendsScreen()
            case .createAccount:
                AccountPrompt(systemImage: "person.2.fill", title: String(localized: "Find your friends"),
                              message: String(localized: "Create an account to search for friends and see their nights."))
                    .frame(maxHeight: .infinity)
            case .chooseUsername:
                // As on Social: a username first, then the search.
                ChooseUsernameView(mode: .create)
            }
        }
        .background(DSColor.background.ignoresSafeArea())
        .liveNightPill()
        .modifier(RouteDestinations(isEnabled: true))
    }
}
