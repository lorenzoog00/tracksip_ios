import Combine
import SwiftUI

private extension AppTabBarCenterTap {
    /// What the bar's centre does now, with RootView's test for a session still being
    /// restored at launch.
    static func now(signedIn: Bool, session: SessionStore, nights: NightStore) -> AppTabBarCenterTap {
        action(signedIn: signedIn, restoringSession: !signedIn && session.currentUserId != nil,
               nightRunning: nights.activeEvent != nil)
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

    @Environment(NightStore.self) private var nightStore
    @Environment(SessionStore.self) private var session
    @Environment(Router.self) private var router
    @EnvironmentObject private var firebase: FirebaseManager
    @EnvironmentObject private var visibility: AppTabBarVisibility
    @EnvironmentObject private var keyboard: KeyboardPresence
    @EnvironmentObject private var covers: AppTabBarCovers
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic
    /// Waits out a close SwiftUI never reports (`unclosed`).
    @Environment(\.clock) private var clock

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
            .sheet(isPresented: $showCreateEvent, onDismiss: { unclosed.remove(.newNight) }) {
                // Started here, the night opens on Nights like anywhere else.
                NewNightScreen()
                    .onAppear { unclosed.insert(.newNight) }
            }
            .fullScreenCover(item: $cameraRequest, onDismiss: { unclosed.remove(.camera) }) { request in
                AppTabBarCamera(request: request, onClose: { cameraRequest = nil })
                    .onAppear { unclosed.insert(.camera) }
            }
            // A close SwiftUI never reports mustn't block the centre for good: well past any
            // dismissal, let go.
            .task(id: isCovering) {
                guard !isCovering, !unclosed.isEmpty else { return }
                try? await clock.sleep(for: .seconds(2))
                guard !Task.isCancelled, !isCovering else { return }
                unclosed.removeAll()
            }
            // The camera closes with its night.
            .onChange(of: nightStore.activeEvent?.id) { _, id in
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
            playHaptic(.selection)
            router.selectedTab = tab
        case .reselect:
            playHaptic(.light)
            onReselect(tab)
        }
    }

    /// The camera on the running night, the New Night sheet, or signed out Create Account.
    private func centerTapped() {
        guard !isCovering, unclosed.isEmpty else { return }
        switch AppTabBarCenterTap.now(signedIn: firebase.isSignedIn, session: session, nights: nightStore) {
        case .camera:
            guard let night = nightStore.activeEvent else { return }
            playHaptic(.light)
            cameraRequest = CameraRequest(eventId: night.id)
        case .newNight:
            playHaptic(.light)
            showCreateEvent = true
        case .createAccount:
            playHaptic(.light)
            onCreateAccount()
        case .waitForSession:
            return
        }
    }
}

/// The centre's new-night sheet and camera.
private nonisolated enum AppTabBarCover: Hashable {
    case newNight, camera
}

/// The bar fed from the app's state, or nothing while hidden.
private struct AppTabBarSlot: View {
    @Environment(NightStore.self) private var nightStore
    @Environment(PhotoNudgeStore.self) private var photoNudge
    @Environment(SessionStore.self) private var session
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
                    nightRunning: nightStore.activeEvent != nil,
                    liveStage: nightStore.activeEvent.map { IntoxicationStage.stage(for: nightStore.currentBAC(for: $0.id)) },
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
        .padding(.top, shown ? AppTabBarLayout.fadeHeight : .zero)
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
        nightStore.activeEvent.map(photoNudge.shows(on:)) ?? false
    }

    private var centerHint: String {
        switch AppTabBarCenterTap.now(signedIn: firebase.isSignedIn, session: session, nights: nightStore) {
        case .camera:
            guard let night = nightStore.activeEvent else { return "" }
            return AppTabBarCenter.cameraHint(isIncognito: night.isIncognito,
                                              hasUsername: friends.postingIdentity.mayPost)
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
            LinearGradient(colors: [DSColor.background.opacity(0), DSColor.background],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: AppTabBarLayout.fadeHeight)
            DSColor.background
        }
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The centre's camera. Only the running night: one that has ended (from the watch, say) or
/// been deleted takes no more photos.
private struct AppTabBarCamera: View {
    @Environment(NightStore.self) private var nightStore
    let request: CameraRequest
    let onClose: () -> Void

    var body: some View {
        if let event = nightStore.activeEvent, event.id == request.eventId {
            // Posts from its own preview, then closes.
            NightCameraScreen(event: event, onClose: onClose)
        } else {
            // The night is over or gone: nothing to take a photo for.
            NightGoneCover()
        }
    }
}

// MARK: - Pages that end above the bar

private nonisolated struct AppTabBarTopKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

private nonisolated struct AppTabBarClaimerKey: EnvironmentKey {
    static let defaultValue = AppTabBarClaimer()
}

extension EnvironmentValues {
    /// Where the bar and the fade over it start, down the screen; nil while it is hidden.
    nonisolated var appTabBarTop: CGFloat? {
        get { self[AppTabBarTopKey.self] }
        set { self[AppTabBarTopKey.self] = newValue }
    }

    /// Where `hidesAppTabBar` hides the bar (`AppTabBarVisibility.claimer`).
    nonisolated var appTabBarClaimer: AppTabBarClaimer {
        get { self[AppTabBarClaimerKey.self] }
        set { self[AppTabBarClaimerKey.self] = newValue }
    }
}

extension View {
    /// Ends this page where the bar starts, so its last row scrolls clear of it. The bar is a
    /// safe area inset round the tabs (`AppTabBarHost`), but that doesn't reach the pages
    /// inside their navigation stacks: every page in one asks for the room itself.
    func endsAboveAppTabBar() -> some View {
        modifier(AboveAppTabBar())
    }
}

private struct AboveAppTabBar: ViewModifier {
    @Environment(\.appTabBarTop) private var barTop
    /// Where the page's safe area ends, down the screen.
    @State private var pageBottom: CGFloat?

    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.bottom, AppTabBarLayout.missingRoom(pageBottom: pageBottom, barTop: barTop))
            // Outside the padding, so the room given never counts as room missing.
            .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).maxY }) { pageBottom = $0 }
    }
}

extension View {
    /// Hides the tab bar while this screen is on screen and `active`, as the full-screen
    /// story pages do. A night camera over the screen keeps the bar hidden
    /// (`AppTabBarRelease`).
    func hidesAppTabBar(active: Bool = true) -> some View {
        modifier(AppTabBarHider(active: active))
    }
}

private struct AppTabBarHider: ViewModifier {
    let active: Bool
    @Environment(\.appTabBarClaimer) private var claimer
    @State private var key = UUID().uuidString
    @State private var onScreen = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                onScreen = true
                claim(active: active, onScreen: true)
            }
            .onChange(of: active) { _, now in
                claim(active: now, onScreen: onScreen)
            }
            .onDisappear {
                onScreen = false
                claimer.leave(key)
            }
    }

    private func claim(active: Bool, onScreen: Bool) {
        guard onScreen else { return }
        if active {
            claimer.hide(key)
        } else {
            claimer.show(key)
        }
    }
}
