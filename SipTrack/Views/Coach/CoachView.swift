import SwiftUI

/// Hands the Coach screen what only AppState holds so far: the nights and the profile.
struct CoachView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        CoachReportsScreen(
            nights: appState.events, showsCalories: appState.showsCalories,
            reportsEnabled: appState.userProfile.aiReportsEnabled == true,
            facts: { event in
                CoachSnapshot.NightFacts(drinks: appState.nightStore.totalDrinks(for: event.id),
                                         peak: appState.nightStore.peakBAC(for: event))
            }
        )
    }
}
