import SwiftUI

/// Hands the Goals screen what only AppState holds so far: the nights and the profile.
struct ChallengesView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        GoalsScreen(showsCalories: appState.showsCalories) {
            ChallengeUtils.progress(challenge: $0, events: appState.events, entries: appState.entries,
                                    drinkTypes: appState.allDrinkTypes, profile: appState.userProfile)
        }
    }
}
