import SwiftUI

/// A night's morning recovery plan: reads the plan and its ticks, keeps a missing photo
/// coming, and draws `RecoveryPlanContent`.
struct RecoveryPlanView: View {
    let eventId: String
    /// Set when the plan is shown in the check-in sheet: a Done button that
    /// closes the sheet replaces the back button.
    var onDone: (() -> Void)? = nil

    @EnvironmentObject var appState: AppState
    @State private var ticked: Set<String>

    init(eventId: String, onDone: (() -> Void)? = nil) {
        self.eventId = eventId
        self.onDone = onDone
        _ticked = State(initialValue: RecoveryPlanTicks.load(eventId: eventId))
    }

    var body: some View {
        ScrollView {
            if let record = appState.morningPlans[eventId] {
                RecoveryPlanContent(model: .make(record, ticked: ticked)) { key in
                    ticked = RecoveryPlanTicks.toggle(key, in: ticked)
                    Haptics.shared.play(.selection)
                }
            } else {
                DSEmptyState(title: "No plan for this night yet")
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
        .task(id: eventId) { await pollForPhotos() }
    }

    /// A photo still being generated when the plan arrived lands in the plan
    /// doc later: re-read it every 5 s for up to 60 s while this is on screen.
    /// The icon tile shows meanwhile, and stays if the photo never comes.
    private func pollForPhotos() async {
        for _ in 0..<MorningPlanDisplay.photoPollAttempts {
            guard let plan = appState.morningPlans[eventId]?.plan,
                  MorningPlanDisplay.hasMissingPhotos(plan) else { return }
            try? await Task.sleep(for: .seconds(MorningPlanDisplay.photoPollSeconds))
            if Task.isCancelled { return }
            await appState.refreshMorningPlan(eventId: eventId)
        }
    }
}
