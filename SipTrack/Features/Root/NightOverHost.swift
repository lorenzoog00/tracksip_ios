import SwiftUI

/// Plays the "Night over" screen over the app when a night ends, wherever that happens: End,
/// the Watch, or a quiet night the app ended itself. It waits until the app is open with
/// its launch logo gone.
struct NightOverHost: ViewModifier {
    /// The Nights stack, which the screen's buttons move.
    @Binding var path: NavigationPath
    /// The tabs are on screen.
    let isReady: Bool
    /// Puts the keyboard away under the screen (`RootEffects.endEditing`).
    let endEditing: () -> Void

    @Environment(NightStore.self) private var nightStore
    @Environment(NightOperations.self) private var nightOps
    @Environment(Router.self) private var router
    @EnvironmentObject private var launch: LaunchFeedState
    @Environment(\.scenePhase) private var scenePhase
    @State private var shown: Shown?
    /// Over the night screen before that turns into its summary, 0.4 s in (`NightScreen`).
    private static let fade = Animation.easeOut(duration: 0.3)

    private struct Shown {
        let summary: NightOverSummary
        let glassStart: CGRect?
    }

    private var canStart: Bool {
        nightOps.nightEnding != nil && shown == nil && isReady && !launch.isCovered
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
            .onChange(of: nightOps.nightEnding) { _, ending in
                if ending == nil, shown != nil { withAnimation(Self.fade) { shown = nil } }
            }
    }

    private func start() {
        guard let ending = nightOps.nightEnding else { return }
        guard let night = nightStore.events.first(where: { $0.id == ending.eventId }), !night.isActive else {
            nightOps.nightEndingClosed()
            return
        }
        endEditing()
        let summary = NightOverSummary(how: ending.how, review: nightStore.nightReview(for: night),
                                       bacNow: nightStore.currentBAC(for: night.id))
        let onNightScreen = ending.how == .you && router.selectedTab == .home
        nightOps.nightEndingPlayed()
        withAnimation(Self.fade) {
            shown = Shown(summary: summary, glassStart: onNightScreen ? NightGlass.frameOnScreen : nil)
        }
    }

    /// The full summary, on Nights. A night screen already there has turned into it.
    private func seeNight(_ summary: NightOverSummary) {
        router.selectedTab = .home
        if path != NavigationPath(.event(summary.eventId)) {
            withoutAnimation { path = NavigationPath(.summary(summary.eventId)) }
        }
        nightOps.nightEndingClosed()
    }

    /// Off the night that ended, back to Nights' own page. A night that ended by itself
    /// leaves any other page where it is.
    private func done(_ summary: NightOverSummary) {
        if summary.how == .you || path == NavigationPath(.event(summary.eventId)) {
            withoutAnimation { path = NavigationPath() }
        }
        nightOps.nightEndingClosed()
    }
}

/// Changes what is under a screen that covers it, so nothing slides about as that comes or goes.
func withoutAnimation(_ change: () -> Void) {
    var still = Transaction()
    still.disablesAnimations = true
    withTransaction(still) { change() }
}
