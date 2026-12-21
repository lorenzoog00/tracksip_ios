import SwiftUI

/// The Goals screen: each goal's row, and the New Goal sheet. How far a goal has come is worked
/// out from the nights, which `ChallengesView` hands in until they have a store of their own.
struct GoalsScreen: View {
    let showsCalories: Bool
    let progress: (Challenge) -> ChallengeProgress
    @Environment(ChallengesStore.self) private var goals
    @State private var showCreate = false

    private var rows: [GoalRow] {
        let shown = ChallengeType.choices(showsCalories: showsCalories)
        return goals.challenges.filter { shown.contains($0.type) }.map { GoalRow(progress($0)) }
    }

    var body: some View {
        let all = rows
        GoalsContent(
            active: all.filter { $0.tone == .active },
            history: all.filter { $0.tone != .active },
            suggestions: GoalFormat.suggestions(showsCalories: showsCalories),
            onCreate: { showCreate = true },
            onDelete: { goals.delete($0) }
        )
        .sheet(isPresented: $showCreate) {
            NavigationStack {
                CreateGoalContent(showsCalories: showsCalories, onCancel: { showCreate = false }) { type, target in
                    let now = Date()
                    goals.add(Challenge(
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
