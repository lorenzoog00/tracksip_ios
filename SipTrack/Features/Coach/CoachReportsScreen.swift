import SwiftUI

/// The Coach screen: builds its snapshot from the reports, the nights and the profile's
/// switches, turns its taps into the store's calls, and owns what it opens (an earlier report,
/// the new comparison sheet).
struct CoachReportsScreen: View {
    @Environment(CoachStore.self) private var coach
    @Environment(NightStore.self) private var nights
    @Environment(ProfileStore.self) private var profile
    @State private var tab: CoachTab = .weekly
    @State private var showNewComparison = false
    @State private var openedId: String?

    var body: some View {
        let snapshot = CoachSnapshot.make(
            reports: coach.coachReports, events: nights.events,
            generatingIds: coach.generatingCoachReportIds, failedIds: coach.failedCoachReportIds,
            showsCalories: profile.showsCalories, reportsEnabled: profile.userProfile.aiReportsEnabled == true,
            facts: { CoachSnapshot.NightFacts(drinks: nights.totalDrinks(for: $0.id), peak: nights.peakBAC(for: $0)) }
        )
        CoachContent(snapshot: snapshot, tab: $tab, actions: actions)
            .navigationDestination(item: $openedId) { id in
                if let item = snapshot.report(id: id) {
                    CoachReportPage(item: item, actions: actions)
                        .endsAboveAppTabBar()
                }
            }
            .sheet(isPresented: $showNewComparison) {
                NewComparisonSheet(nights: nights.events)
            }
    }

    private var actions: CoachActions {
        CoachActions(
            open: { openedId = $0 },
            retry: { coach.retryCoachReport(id: $0) },
            delete: { id in
                if openedId == id { openedId = nil }
                coach.deleteCoachReport(id: id)
            },
            cancel: { coach.cancelCoachReport(id: $0) },
            newComparison: { showNewComparison = true }
        )
    }
}

/// "Compare two nights": the ended nights, newest first, and the request for the report.
struct NewComparisonSheet: View {
    let nights: [NightEvent]
    @Environment(CoachStore.self) private var coach
    @Environment(\.dismiss) private var dismiss
    @State private var pick = ComparisonPick()

    private var pastEvents: [NightEvent] {
        nights.filter { $0.endTime != nil }.sorted { $0.startTime > $1.startTime }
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
        coach.generateComparisonReport(eventA: a, eventB: b)
        dismiss()
    }
}
