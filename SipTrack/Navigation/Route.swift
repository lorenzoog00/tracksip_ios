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
    case subscription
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
