import SwiftUI

/// Connects the Coach screen to app state: builds its snapshot, turns its taps into calls,
/// and owns what it opens (an earlier report, the new comparison sheet).
struct CoachView: View {
    @EnvironmentObject var appState: AppState
    @State private var tab: CoachTab = .weekly
    @State private var showNewComparison = false
    @State private var openedId: String?

    var body: some View {
        let snapshot = CoachSnapshot.make(
            reports: appState.coachReports, events: appState.events,
            generatingId: appState.generatingCoachReportId, failedIds: appState.failedCoachReportIds,
            showsCalories: appState.showsCalories, reportsEnabled: appState.userProfile.aiReportsEnabled == true,
            facts: { event in
                CoachSnapshot.NightFacts(drinks: appState.totalDrinks(for: event.id),
                                         peak: appState.peakBAC(for: event))
            }
        )
        CoachContent(snapshot: snapshot, tab: $tab, actions: actions)
            .navigationDestination(item: $openedId) { id in
                if let item = snapshot.report(id: id) {
                    CoachReportPage(item: item, actions: actions)
                        .endsAboveAppTabBar()
                }
            }
            .sheet(isPresented: $showNewComparison) {
                NewComparisonSheet()
            }
    }

    private var actions: CoachActions {
        CoachActions(
            open: { openedId = $0 },
            retry: { appState.retryCoachReport(id: $0) },
            delete: { id in
                if openedId == id { openedId = nil }
                appState.deleteCoachReport(id: id)
            },
            cancel: { appState.cancelCoachReport(id: $0) },
            newComparison: { showNewComparison = true }
        )
    }
}

/// Connects "Compare two nights" to app state: the ended nights, newest first, and the
/// request for the report.
struct NewComparisonSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var pick = ComparisonPick()

    private var pastEvents: [NightEvent] {
        appState.events.filter { $0.endTime != nil }.sorted { $0.startTime > $1.startTime }
    }

    var body: some View {
        NavigationStack {
            NewComparisonContent(nights: pastEvents.map { ComparisonNight($0) }, pick: $pick,
                                 onCancel: { dismiss() }, onCompare: compare)
        }
    }

    private func compare() {
        guard pick.isComplete,
              let a = pastEvents.first(where: { $0.id == pick.a }),
              let b = pastEvents.first(where: { $0.id == pick.b })
        else { return }
        appState.generateComparisonReport(eventA: a, eventB: b)
        dismiss()
    }
}
