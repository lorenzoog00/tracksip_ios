import SwiftUI

// MARK: - NightStatsSheet

/// The night in progress, "How am I going?". It reads the night from app state as a
/// `NightReview` up to now, the Summary's source, and draws it with `NightProgressContent`;
/// it owns the clock, the question before a drink is taken out, and the full chart.
struct NightStatsSheet: View {
    let eventId: String
    var opensAtTimeline = false
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var pendingRemoval: PendingRemoval?
    @State private var showsChart = false

    private var event: NightEvent? { appState.events.first { $0.id == eventId } }

    /// The night as of now; app state's clock redraws it.
    private var snapshot: NightProgressSnapshot? {
        guard let event else { return nil }
        _ = appState.bacTick
        let now = Date.now
        return NightProgressSnapshot.make(
            review: appState.nightReview(for: event, now: now),
            currentBAC: appState.currentBAC(for: eventId),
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
                                remove: { askToRemove($0) }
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
            .confirmationDialog(
                removalTitle,
                isPresented: Binding(
                    get: { pendingRemoval != nil },
                    set: { if !$0 { pendingRemoval = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingRemoval
            ) { pending in
                Button("Remove", role: .destructive) {
                    appState.deleteEntry(pending.entry.id)
                    Haptics.shared.play(.light)
                }
                Button("Cancel", role: .cancel) {}
            } message: { pending in
                Text(pending.impact.message)
            }
            .sheet(isPresented: $showsChart) {
                if let current {
                    NightChartSheet(data: current.chart)
                }
            }
        }
    }

    // MARK: - Removing a mistaken drink

    private struct PendingRemoval: Identifiable {
        let entry: DrinkEntry
        let drinkName: String
        let impact: BACRemovalImpact
        var id: String { entry.id }
    }

    /// Reads the BAC effect once, when the user asks, so the dialog shows the numbers for
    /// that moment rather than recomputing the model on every render. Only tonight's drinks
    /// offer it (`NightProgressSnapshot.canRemove`).
    private func askToRemove(_ row: NightProgressSnapshot.Row) {
        guard case .drink(let id) = row.kind, event?.isActive == true,
              let entry = appState.entries.first(where: { $0.id == id }),
              let impact = appState.removalImpact(ofEntry: id) else { return }
        let name = appState.allDrinkTypes.first { $0.id == entry.drinkTypeId }?.name ?? "this drink"
        pendingRemoval = PendingRemoval(entry: entry, drinkName: name, impact: impact)
    }

    private var removalTitle: String {
        guard let pending = pendingRemoval else { return "" }
        let time = pending.entry.timestamp.formatted(date: .omitted, time: .shortened)
        return "Remove \(pending.drinkName) (\(time))?"
    }
}

// MARK: - Full chart

/// The night's full chart, which can be touched and turned, over the sheet.
private struct NightChartSheet: View {
    let data: NightBACChartData
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                NightBACChartCard(data: data)
                    .padding(.horizontal, DSSpacing.m)
                    .padding(.vertical, DSSpacing.s)
            }
            .background(DSColor.background)
            .navigationTitle("BAC timeline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Label("Close", systemImage: "xmark")
                    }
                }
            }
        }
    }
}
