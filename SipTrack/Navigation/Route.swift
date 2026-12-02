import Foundation

enum ProfileGuideTarget: Hashable {
    case water
    case calories
    case analysis
}

/// The pages Settings pushes. `Route.settings` opens one directly.
enum SettingsPage: Hashable {
    case editProfile, account, bodyAndLimits, aiFeatures, notifications, privacy, lockScreenAndHaptics
}

extension ProfileGuideTarget {
    /// Where a Getting Started "Show me" link lands: water reminders and the nightly
    /// calorie limit are on Notifications, AI reports on AI features.
    var settingsPage: SettingsPage {
        switch self {
        case .water, .calories: return .notifications
        case .analysis: return .aiFeatures
        }
    }
}

enum EventGuideTarget: Hashable, Identifiable {
    case water, drinks

    var id: Self { self }
}

enum Route: Hashable {
    case event(String)
    case guidedEvent(String, EventGuideTarget)
    case summary(String)
    case stories(String)
    case calendar
    case dashboard
    case challenges
    case drinks
    case guidedDrinkCalories
    /// Settings, from the top.
    case profile
    /// The Settings page a Getting Started link points at, with that row highlighted.
    case guidedProfile(ProfileGuideTarget)
    case settings(SettingsPage)
    case gettingStarted
    /// `signUp` decides which half of `AuthView` opens. A "Create Account"
    /// button that lands on a form headed "Sign In" reads as a dead end: the
    /// way across is a small link below the password field.
    case auth(signUp: Bool)
    case coach
}

extension Route {
    /// Every "Enable AI reports" link: straight to the AI features page.
    static let enableAIReports = Route.settings(.aiFeatures)
}

/// Which tab's stack a `Route` is pushed on. Nights takes every route. Social takes the
/// ones Settings brings with it, but never a night screen: the night screen raises
/// toasts above its bar and ends itself only on Nights, so on Social "Posted · Undo"
/// would sit over Water / Food / End Night.
enum RouteHost: Hashable {
    case nights, social

    /// A night (live, guided, its summary or stories) and the calendar that lists them.
    /// From the other tabs they go through `AppState.pendingEventRoute`, which switches to
    /// Nights and pushes them there, as the live night pill does. Coach, the dashboard,
    /// challenges and drinks open no night, so they push wherever they are.
    static func opensOnNights(_ route: Route) -> Bool {
        switch route {
        case .event, .guidedEvent, .summary, .stories, .calendar:
            return true
        case .dashboard, .challenges, .drinks, .guidedDrinkCalories, .profile, .guidedProfile,
             .settings, .gettingStarted, .auth, .coach:
            return false
        }
    }

    /// Whether a link to `route` pushes on this host's own stack. When it doesn't, it
    /// sets `pendingEventRoute` instead.
    func pushes(_ route: Route) -> Bool {
        self == .nights || !Self.opensOnNights(route)
    }

    /// Whether `pendingEventRoute` swaps the Nights stack for just `route` instead of
    /// pushing it. A night never sits on an earlier copy of itself: the hub's status
    /// line can open the same night again and again. A guided night pushes when Nights'
    /// own Getting Started sent it, so Back returns there. Sent from another tab, there's
    /// nothing on Nights to return to, and a push could stack a second copy of the night
    /// Nights already shows.
    static func replacesNightsStack(with route: Route, fromAnotherTab: Bool) -> Bool {
        switch route {
        case .event:
            return true
        case .guidedEvent:
            return fromAnotherTab
        default:
            return false
        }
    }
}
