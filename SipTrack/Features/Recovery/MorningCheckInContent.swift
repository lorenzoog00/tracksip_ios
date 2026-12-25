import SwiftUI

/// "How are you feeling?": the night it is about, six tiles (more than one can be picked),
/// then the button for the plan or what stands in its way.
struct MorningCheckInContent: View {
    struct Model {
        enum Status { case ready, building, failed, unavailable, aiOff }

        /// "MORNING AFTER · SATURDAY NIGHT".
        let label: String
        /// The night in one line: drinks, the top one, when it ended, water.
        let recap: String
        let status: Status
        /// Some night's plan is being built, so a new one waits.
        var isBusy = false
    }

    struct Actions {
        var getPlan: (Set<Symptom>) -> Void = { _ in }
        var changeAnswers: () -> Void = {}
        var close: () -> Void = {}
        var enableAI: () -> Void = {}
    }

    let model: Model
    var actions = Actions()
    @State private var selected: Set<Symptom>
    @Environment(\.playHaptic) private var playHaptic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: Model, actions: Actions = Actions(), selected: Set<Symptom> = []) {
        self.model = model
        self.actions = actions
        _selected = State(initialValue: selected)
    }

    /// What the button's place shows, in the order the checks win.
    static func status(building: Bool, aiEnabled: Bool, unavailable: Bool, failed: Bool) -> Model.Status {
        if building { return .building }
        if !aiEnabled { return .aiOff }
        if unavailable { return .unavailable }
        return failed ? .failed : .ready
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.label)
                .dsText(.caption, color: DSColor.textSecondary)
            Text(MorningPlanDisplay.checkInTitle)
                .dsText(.largeTitle, color: DSColor.textPrimary)
                .padding(.top, DSSpacing.xs)
            Text(model.recap)
                .dsText(.body, color: DSColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DSSpacing.xxs)
            Text(MorningPlanDisplay.checkInHint)
                .dsText(.footnote, color: DSColor.textTertiary)
                .padding(.top, DSSpacing.l)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: DSSpacing.s), count: 2),
                      spacing: DSSpacing.s) {
                ForEach(Symptom.allCases, id: \.self) { tile($0) }
            }
            .disabled(model.status == .building || model.status == .unavailable)
            .padding(.top, DSSpacing.s)

            status
                .padding(.top, DSSpacing.l)

            Text(MorningPlanDisplay.disclosure)
                .dsText(.footnote, color: DSColor.textTertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DSSpacing.s)
        }
        // What stands in the button's place is taller than it: the line under it moves along.
        .animation(reduceMotion ? nil : DSMotion.travel, value: model.status)
        .dsScreenColumn()
    }

    private func tile(_ symptom: Symptom) -> some View {
        let on = selected.contains(symptom)
        return Button {
            selected = MorningCheckIn.toggle(symptom, in: selected)
            playHaptic(.selection)
        } label: {
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                Text(symptom.emoji)
                    .dsText(.largeTitle)
                Text(symptom.label)
                    .dsText(.headline, color: on ? DSColor.onPrimary : DSColor.textPrimary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DSSpacing.m)
            .background(on ? DSColor.primaryFill : DSColor.surface,
                        in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
            .animation(DSMotion.snap, value: on)
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityLabel(symptom.label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder
    private var status: some View {
        let canAsk = !selected.isEmpty && !model.isBusy
        switch model.status {
        case .ready:
            Button(MorningPlanDisplay.checkInButton) { actions.getPlan(selected) }
                .buttonStyle(.dsPrimary)
                .disabled(!canAsk)
        case .building:
            VStack(spacing: 0) {
                DSPulseLine(color: DSColor.accent)
                    .frame(height: DSSize.sparkline)
                DSEmptyState(title: String(localized: "Building your plan"), message: String(localized: "Picking what fits this morning…"))
            }
        case .failed:
            DSEmptyState(systemImage: "exclamationmark.triangle", title: String(localized: "Plan failed"),
                         message: String(localized: "Could not reach AI service")) {
                Button("Retry") { actions.getPlan(selected) }
                    .buttonStyle(.dsPrimary)
                    .disabled(!canAsk)
            }
        case .unavailable:
            DSEmptyState(systemImage: "fork.knife", title: String(localized: "No plan this time"),
                         message: MorningPlanDisplay.unavailableLine) {
                Button("Close", action: actions.close)
                    .buttonStyle(.dsPrimary)
                Button("Change my answers", action: actions.changeAnswers)
                    .buttonStyle(.dsSecondary)
            }
        case .aiOff:
            DSEmptyState(systemImage: "sparkles", title: String(localized: "AI reports are off"),
                         message: MorningPlanDisplay.enableAILine) {
                Button("Turn them on", action: actions.enableAI)
                    .buttonStyle(.dsPrimary)
            }
        }
    }
}

extension MorningCheckInContent.Model {
    /// A Saturday night, for the preview and the screenshot test.
    static func sample(_ status: Status = .ready) -> Self {
        Self(label: "MORNING AFTER · SATURDAY NIGHT",
             recap: "6 drinks, mostly IPA. Ended 2:40 AM. 3 waters.",
             status: status)
    }
}

#Preview {
    ScrollView {
        MorningCheckInContent(model: .sample(), selected: [.headache])
    }
    .background(DSColor.background)
    .preferredColorScheme(.dark)
}
