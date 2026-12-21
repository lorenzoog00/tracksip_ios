import SwiftUI

/// The Goals screen: each goal's row, and the New Goal sheet. How far a goal has come is worked
/// out from the nights.
struct GoalsScreen: View {
    @Environment(ChallengesStore.self) private var goals
    @Environment(NightStore.self) private var nights
    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(ProfileStore.self) private var profile
    @State private var showCreate = false
    /// The popular goal New Goal opens on, or nil for the default.
    @State private var preset: GoalSuggestion?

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
            onCreate: { preset = nil; showCreate = true },
            onPick: { preset = $0; showCreate = true },
            onDelete: { goals.delete($0) }
        )
        .sheet(isPresented: $showCreate) {
            NavigationStack {
                CreateGoalContent(showsCalories: showsCalories, type: preset?.type ?? .maxDrinksPerWeek,
                                  target: preset?.target, onCancel: { showCreate = false }) { type, target in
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
