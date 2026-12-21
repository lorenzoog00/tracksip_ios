import SwiftUI

/// Plays the "Night over" screen over the app when a night ends, wherever that happens: End,
/// the Watch, or a quiet night the app ended itself. It waits until the app is open with
/// its launch logo gone.
struct NightOverHost: ViewModifier {
    /// The Nights stack, which the screen's buttons move.
    @Binding var path: NavigationPath
    /// The tabs are on screen.
    let isReady: Bool

    @EnvironmentObject private var appState: AppState
    @Environment(Router.self) private var router
    @ObservedObject private var launch = LaunchFeedState.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var shown: Shown?

    private struct Shown {
        let summary: NightOverSummary
        let glassStart: CGRect?
    }

    private var canStart: Bool {
        appState.nightOps.nightEnding != nil && shown == nil && isReady && !launch.isCovered
            && scenePhase == .active
            // A tapped morning notification: its check-in is a sheet over this.
            && router.pendingCheckIn == nil
    }

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(shown != nil)
            .overlay {
                if let shown {
                    NightOverContent(
                        summary: shown.summary,
                        glassStart: shown.glassStart,
                        onSeeNight: { seeNight(shown.summary) },
                        onDone: { done(shown.summary) }
                    )
                    .transition(.opacity)
                }
            }
            .onChange(of: canStart, initial: true) { _, ready in
                if ready { start() }
            }
            // A new night, or a sign-out.
            .onChange(of: appState.nightOps.nightEnding) { _, ending in
                if ending == nil, shown != nil { hide() }
            }
    }

    private func start() {
        guard let ending = appState.nightOps.nightEnding else { return }
        guard let night = appState.events.first(where: { $0.id == ending.eventId }), !night.isActive else {
            appState.nightOps.nightEndingClosed()
            return
        }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let summary = NightOverSummary(how: ending.how, review: appState.nightStore.nightReview(for: night),
                                       bacNow: appState.nightStore.currentBAC(for: night.id))
        let onNightScreen = ending.how == .you && router.selectedTab == .home
        appState.nightOps.nightEndingPlayed()
        withAnimation(.easeOut(duration: 0.3)) {
            shown = Shown(summary: summary, glassStart: onNightScreen ? NightGlass.frameOnScreen : nil)
        }
    }

    /// The full summary, on Nights. A night screen already there has turned into it.
    private func seeNight(_ summary: NightOverSummary) {
        router.selectedTab = .home
        if path != stack(.event(summary.eventId)) { setPath(stack(.summary(summary.eventId))) }
        appState.nightOps.nightEndingClosed()
    }

    /// Off the night that ended, back to Nights' own page. A night that ended by itself
    /// leaves any other page where it is.
    private func done(_ summary: NightOverSummary) {
        if summary.how == .you || path == stack(.event(summary.eventId)) { setPath(NavigationPath()) }
        appState.nightOps.nightEndingClosed()
    }

    private func stack(_ route: Route) -> NavigationPath {
        var stack = NavigationPath()
        stack.append(route)
        return stack
    }

    /// Under the screen, so nothing slides about as it fades.
    private func setPath(_ new: NavigationPath) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { path = new }
    }

    private func hide() {
        withAnimation(.easeOut(duration: 0.3)) { shown = nil }
    }
}
