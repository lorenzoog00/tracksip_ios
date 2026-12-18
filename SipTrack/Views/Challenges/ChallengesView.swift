import SwiftUI

/// Connects the Goals screen to app state: works out each goal's progress, and owns the
/// New Goal sheet.
struct ChallengesView: View {
    @EnvironmentObject var appState: AppState
    @State private var showCreate = false

    private var rows: [GoalRow] {
        let shown = ChallengeType.choices(showsCalories: appState.showsCalories)
        return appState.challenges.filter { shown.contains($0.type) }.map {
            GoalRow(ChallengeUtils.progress(
                challenge: $0,
                events: appState.events,
                entries: appState.entries,
                drinkTypes: appState.allDrinkTypes,
                profile: appState.userProfile
            ))
        }
    }

    var body: some View {
        let all = rows
        GoalsContent(
            active: all.filter { $0.tone == .active },
            history: all.filter { $0.tone != .active },
            suggestions: GoalFormat.suggestions(showsCalories: appState.showsCalories),
            onCreate: { showCreate = true },
            onDelete: { appState.deleteChallenge($0) }
        )
        .sheet(isPresented: $showCreate) {
            NavigationStack {
                CreateGoalContent(showsCalories: appState.showsCalories, onCancel: { showCreate = false }) { type, target in
                    let now = Date()
                    appState.addChallenge(Challenge(
                        id: generateId(),
                        type: type,
                        target: target,
                        startDate: now,
                        endDate: ChallengeUtils.defaultEndDate(for: type, from: now),
                        createdAt: now,
                        completed: false
                    ))
                    showCreate = false
                }
            }
        }
    }
}
