import SwiftUI

/// The screen for each `Route`. Registered at the root of the Nights stack, and by the
/// Search and Settings tabs' roots, whose stacks have no table of their own. There `host`
/// is `.social`, and the night routes never get here (`RouteHost.pushes`).
struct RouteDestinationView: View {
    @Environment(SessionStore.self) private var session
    let route: Route
    var host: RouteHost = .nights

    var body: some View {
        Group {
            switch route {
            case .event(let id):
                NightScreen(eventId: id)
            case .guidedEvent(let id, let target):
                NightScreen(eventId: id, guideTarget: target)
            case .summary(let id):
                SummaryScreen(eventId: id)
            case .stories(let id):
                StoryScreen(eventId: id)
            case .reel(let id):
                ReelScreen(eventId: id, pushed: true)
            case .calendar:
                CalendarScreen()
            case .dashboard:
                StatsScreen()
            case .challenges:
                GoalsScreen()
            case .drinks:
                DrinksScreen()
            case .guidedDrinkCalories:
                DrinksScreen(highlightsCalories: true)
            case .profile:
                SettingsView()
            case .guidedProfile(let target):
                SettingsPageView(page: target.settingsPage, guideTarget: target)
            case .settings(let page):
                SettingsPageView(page: page)
            case .gettingStarted:
                if let userID = session.currentUserId {
                    GettingStartedView(userID: userID, host: host)
                        .id(userID)
                }
            case .auth(let signUp):
                AuthView(startOnSignUp: signUp)
            case .coach:
                CoachReportsScreen()
            }
        }
        .endsAboveAppTabBar()
    }
}
