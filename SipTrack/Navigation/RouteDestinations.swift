import SwiftUI

/// The `Route` table for the Settings and Search tabs' stacks. Settings, its pages and
/// Getting Started push here; a night screen never does (`RouteHost.opensOnNights`): it
/// opens on Nights.
struct RouteDestinations: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.navigationDestination(for: Route.self) { route in
                if RouteHost.social.pushes(route) {
                    RouteDestinationView(route: route, host: .social)
                } else {
                    OpenOnNights(route: route)
                }
            }
        } else {
            content
        }
    }
}

/// A night route that reached another tab's stack anyway (links there send it straight to
/// Nights; this is the backstop): hands it to Nights, which switches tabs, then pops
/// itself once the push has finished and that tab is out of sight.
private struct OpenOnNights: View {
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    let route: Route

    var body: some View {
        AppColors.background
            .ignoresSafeArea()
            .task {
                router.pendingEventRoute = route
                // A pop during the push animation can be dropped.
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                dismiss()
            }
    }
}

extension NavigationPath {
    /// A stack with this one route on it.
    init(_ route: Route) {
        self.init()
        append(route)
    }
}
