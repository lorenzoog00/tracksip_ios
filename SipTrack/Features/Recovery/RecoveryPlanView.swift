import SwiftUI

/// A night's morning recovery plan: reads the plan and its ticks, keeps a missing photo
/// coming, and draws `RecoveryPlanContent`.
struct RecoveryPlanView: View {
    let eventId: String
    /// Set when the plan is shown in the check-in sheet: a Done button that
    /// closes the sheet replaces the back button.
    var onDone: (() -> Void)? = nil

    @Environment(ReportsStore.self) private var reports
    @Environment(\.playHaptic) private var playHaptic
    @State private var ticked: Set<String>

    init(eventId: String, onDone: (() -> Void)? = nil) {
        self.eventId = eventId
        self.onDone = onDone
        _ticked = State(initialValue: RecoveryPlanTicks.load(eventId: eventId))
    }

    var body: some View {
        ScrollView {
            if let record = reports.morningPlans[eventId] {
                RecoveryPlanContent(model: .make(record, ticked: ticked)) { key in
                    withAnimation(DSMotion.snap) { ticked = RecoveryPlanTicks.toggle(key, in: ticked) }
                    playHaptic(.selection)
                }
            } else {
                DSEmptyState(title: String(localized: "No plan for this night yet"))
            }
        }
        .background(DSColor.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(onDone != nil)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if let onDone {
                    Button("Done") { onDone() }
                        .fontWeight(.semibold)
                        .tint(DSColor.textPrimary)
                }
            }
        }
        .task(id: eventId) { await reports.keepPhotosComing(eventId: eventId) }
    }
}
