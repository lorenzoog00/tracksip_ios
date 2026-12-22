import SwiftUI

/// The night in progress, "How am I going?". It reads the night from `NightStore` as a
/// `NightReview` up to now, the Summary's source, and draws it with `NightProgressContent`;
/// it owns the clock, taking a drink out (as the night screen does, with "Undo") and the full
/// chart.
struct NightProgressScreen: View {
    let eventId: String
    @Environment(NightStore.self) private var nights
    @Environment(LiveNightController.self) private var liveNight
    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(ProfileStore.self) private var profile
    @Environment(NightActions.self) private var actions
    @Environment(\.playHaptic) private var playHaptic
    @Environment(\.dismiss) private var dismiss
    @State private var showsChart = false

    private var event: NightEvent? { nights.events.first { $0.id == eventId } }

    /// The night as of now; the live night's clock redraws it.
    private var snapshot: NightProgressSnapshot? {
        guard let event else { return nil }
        _ = liveNight.bacTick
        let now = Date.now
        return NightProgressSnapshot.make(
            review: nights.nightReview(for: event, now: now),
            currentBAC: nights.currentBAC(for: eventId),
            drinkTypes: catalog.allDrinkTypes,
            profile: profile.userProfile,
            now: now
        )
    }

    var body: some View {
        let current = snapshot
        NavigationStack {
            ScrollView {
                if let current {
                    NightProgressContent(
                        snapshot: current,
                        actions: NightProgressActions(openChart: { showsChart = true }, remove: remove)
                    )
                }
            }
            .background(DSColor.background)
            .navigationTitle("How am I going?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showsChart) {
                if let current {
                    NightChartSheet(data: current.chart)
                }
            }
        }
    }

    /// Only tonight's drinks offer it (`NightProgressSnapshot.canRemove`).
    private func remove(_ row: NightProgressSnapshot.Row) {
        guard case .drink(let id) = row.kind, event?.isActive == true,
              let entry = nights.entries.first(where: { $0.id == id }) else { return }
        actions.remove(.drink(entry), drinkTypes: catalog.allDrinkTypes, playHaptic: playHaptic)
    }
}
