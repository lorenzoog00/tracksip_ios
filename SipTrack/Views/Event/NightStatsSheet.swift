import SwiftUI

// MARK: - NightStatsSheet

/// The night in progress, "How am I going?". It reads the night from app state as a
/// `NightReview` up to now, the Summary's source, and draws it with `NightProgressContent`;
/// it owns the clock, taking a drink out (as the night screen does, with "Undo") and the full
/// chart.
struct NightStatsSheet: View {
    let eventId: String
    var opensAtTimeline = false
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var showsChart = false

    private var event: NightEvent? { appState.events.first { $0.id == eventId } }

    /// The night as of now; app state's clock redraws it.
    private var snapshot: NightProgressSnapshot? {
        guard let event else { return nil }
        _ = appState.liveNight.bacTick
        let now = Date.now
        return NightProgressSnapshot.make(
            review: appState.nightStore.nightReview(for: event, now: now),
            currentBAC: appState.nightStore.currentBAC(for: eventId),
            drinkTypes: appState.allDrinkTypes,
            profile: appState.userProfile,
            now: now
        )
    }

    var body: some View {
        let current = snapshot
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    if let current {
                        NightProgressContent(
                            snapshot: current,
                            actions: NightProgressActions(
                                openChart: { showsChart = true },
                                remove: { remove($0) }
                            )
                        )
                    }
                }
                .task {
                    guard opensAtTimeline else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    scroll.scrollTo(NightProgressContent.timelineAnchor, anchor: .top)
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

    // MARK: - Removing a mistaken drink

    /// Only tonight's drinks offer it (`NightProgressSnapshot.canRemove`).
    private func remove(_ row: NightProgressSnapshot.Row) {
        guard case .drink(let id) = row.kind, event?.isActive == true,
              let entry = appState.entries.first(where: { $0.id == id }) else { return }
        NightLogRemoval.remove(.drink(entry), from: appState)
    }
}
