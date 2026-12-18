import SwiftUI

/// The sheet RootView presents for `Router.pendingCheckIn`. A night that already had its plan
/// when the sheet opened (an old notification) opens straight on the plan; otherwise on the
/// check-in, which pushes the plan when it arrives. Closing sets `pendingCheckIn` back to nil.
struct MorningCheckInSheet: View {
    let pending: PendingCheckIn
    @Environment(Router.self) private var router
    /// Decided once, when the sheet opens: a plan that arrives while the check-in is on
    /// screen is pushed, not swapped in.
    @State private var opensOnPlan: Bool

    init(pending: PendingCheckIn, opensOnPlan: Bool) {
        self.pending = pending
        _opensOnPlan = State(initialValue: opensOnPlan)
    }

    var body: some View {
        NavigationStack {
            if opensOnPlan {
                RecoveryPlanView(eventId: pending.eventId, onDone: { router.pendingCheckIn = nil })
            } else {
                MorningCheckInScreen(eventId: pending.eventId, preselected: pending.preselected)
            }
        }
    }
}

/// The morning check-in of one night. It reads the night and its plan's progress from the
/// app's state for `MorningCheckInContent`, asks for the plan and pushes it when it arrives.
struct MorningCheckInScreen: View {
    let eventId: String
    let preselected: Symptom?
    @EnvironmentObject private var appState: AppState
    @Environment(Router.self) private var router

    var body: some View {
        ScrollView {
            if let model {
                MorningCheckInContent(model: model, actions: actions,
                                      selected: Set([preselected].compactMap { $0 }))
            } else {
                DSEmptyState(systemImage: "moon.zzz", title: "This night is no longer here")
            }
        }
        .background(DSColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                DSIconButton(systemName: "xmark", label: "Close", size: .small, action: close)
            }
        }
        // Pushed when the plan arrives. The plan view hides its back button.
        .navigationDestination(isPresented: .constant(appState.morningPlans[eventId] != nil)) {
            RecoveryPlanView(eventId: eventId, onDone: close)
        }
    }

    private var model: MorningCheckInContent.Model? {
        guard let event = appState.events.first(where: { $0.id == eventId }) else { return nil }
        return MorningCheckInContent.Model(
            label: MorningPlanDisplay.checkInLabel(nightStart: event.startTime),
            recap: appState.morningRecap(for: event),
            status: MorningCheckInContent.status(
                building: appState.buildingMorningPlanFor == eventId,
                aiEnabled: appState.userProfile.aiReportsEnabled == true,
                unavailable: appState.morningPlanUnavailable.contains(eventId),
                failed: appState.morningPlanFailed.contains(eventId)),
            isBusy: appState.buildingMorningPlanFor != nil)
    }

    private var actions: MorningCheckInContent.Actions {
        MorningCheckInContent.Actions(
            getPlan: { appState.requestMorningPlan(eventId: eventId, symptoms: $0) },
            changeAnswers: { _ = appState.morningPlanUnavailable.remove(eventId) },
            close: close,
            enableAI: {
                close()
                router.pendingEventRoute = .enableAIReports
            })
    }

    private func close() {
        router.pendingCheckIn = nil
    }
}
