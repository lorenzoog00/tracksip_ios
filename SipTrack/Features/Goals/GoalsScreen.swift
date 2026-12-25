import SwiftUI

/// The Goals screen: each goal's row, and the New Goal sheet. How far a goal has come is worked
/// out from the nights.
struct GoalsScreen: View {
    @Environment(ChallengesStore.self) private var goals
    @Environment(NightStore.self) private var nights
    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(ProfileStore.self) private var profile
    @Environment(\.playHaptic) private var playHaptic
    /// New Goal while it is up, on a popular goal's kind and target or on the default.
    @State private var newGoal: NewGoal?

    private struct NewGoal: Identifiable {
        let id = UUID()
        var type = ChallengeType.maxDrinksPerWeek
        var target: Double?
    }

    private var showsCalories: Bool { profile.showsCalories }

    private var rows: [GoalRow] {
        let shown = ChallengeType.choices(showsCalories: showsCalories)
        return goals.challenges.filter { shown.contains($0.type) }.map {
            GoalRow(ChallengeUtils.progress(challenge: $0, events: nights.events, entries: nights.entries, foods: nights.foodEntries,
                                            drinkTypes: catalog.allDrinkTypes, profile: profile.userProfile))
        }
    }

    var body: some View {
        let all = rows
        GoalsContent(
            active: all.filter { $0.tone == .active },
            history: all.filter { $0.tone != .active },
            suggestions: GoalFormat.suggestions(showsCalories: showsCalories),
            onCreate: { newGoal = NewGoal() },
            onPick: { newGoal = NewGoal(type: $0.type, target: $0.target) },
            onDelete: { goals.delete($0) }
        )
        .sheet(item: $newGoal) { draft in
            NavigationStack {
                CreateGoalContent(showsCalories: showsCalories, type: draft.type, target: draft.target,
                                  onCancel: { newGoal = nil }) { type, target in
                    playHaptic(.success)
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
                    newGoal = nil
                }
            }
        }
    }
}
