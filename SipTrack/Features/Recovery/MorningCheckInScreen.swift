import SwiftUI

/// The sheet RootView presents for `Router.pendingCheckIn`. A tapped morning notification or
/// memory opens on the night's recap, whose "How are you feeling?" pushes the check-in (only
/// while one is due). Otherwise a night that already had its plan when the sheet opened (an old
/// notification) opens straight on the plan, and any other on the check-in, which pushes the
/// plan when it arrives. Closing sets `pendingCheckIn` back to nil.
struct MorningCheckInSheet: View {
    let pending: PendingCheckIn
    @Environment(Router.self) private var router
    /// Decided once, when the sheet opens: a plan that arrives while the check-in is on
    /// screen is pushed, not swapped in.
    @State private var opensOnPlan: Bool
    @State private var checkInDue: Bool
    @State private var checkingIn = false

    init(pending: PendingCheckIn, opensOnPlan: Bool, checkInDue: Bool) {
        self.pending = pending
        _opensOnPlan = State(initialValue: opensOnPlan)
        _checkInDue = State(initialValue: checkInDue)
    }

    var body: some View {
        NavigationStack {
            if pending.opensOnRecap {
                MorningRecapScreen(eventId: pending.eventId,
                                   checkIn: checkInDue ? { checkingIn = true } : nil,
                                   close: { router.pendingCheckIn = nil })
                    .navigationDestination(isPresented: $checkingIn) {
                        MorningCheckInScreen(eventId: pending.eventId, preselected: nil)
                    }
            } else if opensOnPlan {
                RecoveryPlanView(eventId: pending.eventId, onDone: { router.pendingCheckIn = nil })
            } else {
                MorningCheckInScreen(eventId: pending.eventId, preselected: pending.preselected)
            }
        }
    }
}

/// The morning check-in of one night. It reads the night and its plan's progress from
/// `ReportsStore` for `MorningCheckInContent`, asks for the plan and pushes it when it arrives.
struct MorningCheckInScreen: View {
    let eventId: String
    let preselected: Symptom?
    @Environment(ReportsStore.self) private var reports
    @Environment(Router.self) private var router
    @Environment(\.playHaptic) private var playHaptic

    var body: some View {
        ScrollView {
            if let model {
                MorningCheckInContent(model: model, actions: actions,
                                      selected: Set([preselected].compactMap { $0 }))
            } else {
                DSEmptyState(systemImage: "moon.zzz", title: String(localized: "This night is no longer here"))
            }
        }
        .background(DSColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                DSIconButton(systemName: "xmark", label: String(localized: "Close"), size: .small, action: close)
            }
        }
        // Pushed when the plan arrives. The plan view hides its back button.
        .navigationDestination(isPresented: .constant(reports.morningPlans[eventId] != nil)) {
            RecoveryPlanView(eventId: eventId, onDone: close)
        }
        .onChange(of: reports.morningPlans[eventId] != nil) { _, arrived in
            if arrived { playHaptic(.success) }
        }
    }

    private var model: MorningCheckInContent.Model? {
        guard let event = reports.night(eventId) else { return nil }
        return MorningCheckInContent.Model(
            label: MorningPlanDisplay.checkInLabel(nightStart: event.startTime),
            recap: reports.morningRecap(for: event),
            status: MorningCheckInContent.status(
                building: reports.buildingMorningPlanFor == eventId,
                aiEnabled: reports.aiReportsEnabled,
                unavailable: reports.morningPlanUnavailable.contains(eventId),
                failed: reports.morningPlanFailed.contains(eventId)),
            isBusy: reports.buildingMorningPlanFor != nil)
    }

    private var actions: MorningCheckInContent.Actions {
        MorningCheckInContent.Actions(
            getPlan: { reports.requestMorningPlan(eventId: eventId, symptoms: $0) },
            changeAnswers: { _ = reports.morningPlanUnavailable.remove(eventId) },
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
