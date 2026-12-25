import SwiftUI

/// "New Goal": the kind of goal from a list, then its target (three presets and − / +),
/// a line on what it means, and Start goal.
struct CreateGoalContent: View {
    let showsCalories: Bool
    let onCancel: () -> Void
    let onStart: (ChallengeType, Double) -> Void
    @State private var type: ChallengeType
    @State private var target: Double
    @Environment(\.playHaptic) private var playHaptic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(showsCalories: Bool, type: ChallengeType = .maxDrinksPerWeek, target: Double? = nil,
         onCancel: @escaping () -> Void, onStart: @escaping (ChallengeType, Double) -> Void) {
        self.showsCalories = showsCalories
        self.onCancel = onCancel
        self.onStart = onStart
        _type = State(initialValue: type)
        _target = State(initialValue: target ?? type.defaultTarget)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DSSectionLabel(String(localized: "Goal type"))
                DSListGroup {
                    ForEach(ChallengeType.choices(showsCalories: showsCalories), id: \.self) { choice in
                        Button {
                            choose(choice, target: choice.defaultTarget)
                        } label: {
                            DSListRow(choice.label, titleWeight: choice == type ? .semibold : .medium,
                                      leading: { DSIconTile(systemName: GoalFormat.icon(choice)) },
                                      trailing: { checkmark(choice == type) })
                        }
                        .buttonStyle(.dsListRow)
                        .accessibilityAddTraits(choice == type ? .isSelected : [])
                    }
                }
                if type != .dryWeek {
                    DSSectionLabel(String(localized: "Target"))
                    targetPicker
                }
                Text(GoalFormat.description(type, target: target))
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DSSpacing.xxs)
                    .padding(.top, DSSpacing.s)
                Button("Start goal") {
                    onStart(type, type == .dryWeek ? 0 : target)
                }
                .buttonStyle(.dsPrimary)
                .padding(.top, DSSpacing.l)
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.bottom, DSSpacing.xl)
        }
        .background(DSColor.background)
        .navigationTitle("New Goal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: onCancel)
            }
        }
    }

    /// The kind and the target change together, with one tick. Another kind can open or close
    /// the whole target card.
    private func choose(_ newType: ChallengeType, target newTarget: Double) {
        guard newType != type || newTarget != target else { return }
        playHaptic(.selection)
        let number = reduceMotion ? DSMotion.fade : DSMotion.snap
        let card = reduceMotion ? nil : DSMotion.travel
        withAnimation(newType == type ? number : card) {
            type = newType
            target = newTarget
        }
    }

    @ViewBuilder
    private func checkmark(_ isOn: Bool) -> some View {
        if isOn {
            Image(systemName: "checkmark")
                .dsText(.body, weight: .semibold)
                .foregroundStyle(DSColor.textPrimary)
                .accessibilityHidden(true)
        }
    }

    private var targetPicker: some View {
        VStack(spacing: DSSpacing.m) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DSSpacing.xs) { presetButtons }
                VStack(alignment: .leading, spacing: DSSpacing.xs) { presetButtons }
            }
            HStack(spacing: DSSpacing.s) {
                stepButton(-1, systemName: "minus", label: String(localized: "Lower target"))
                Text(GoalFormat.value(target, for: type))
                    .dsText(.largeTitle)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .opacity : .numericText(value: target))
                    .foregroundStyle(DSColor.textPrimary)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Target \(GoalFormat.value(target, for: type))")
                stepButton(1, systemName: "plus", label: String(localized: "Raise target"))
            }
        }
        .dsCard()
    }

    /// − or +, off at the end of the range.
    private func stepButton(_ direction: Double, systemName: String, label: String) -> some View {
        let next = GoalFormat.stepped(target, by: direction, for: type)
        return DSIconButton(systemName: systemName, label: label, fill: .raised) {
            if let next { choose(type, target: next) }
        }
        .disabled(next == nil)
    }

    private var presetButtons: some View {
        ForEach(GoalFormat.presets(type), id: \.label) { preset in
            let isOn = abs(target - preset.value) < GoalFormat.step(type) / 1000
            Button("\(preset.label) · \(GoalFormat.value(preset.value, for: type))") {
                choose(type, target: preset.value)
            }
            .buttonStyle(.dsPill(isOn ? .primary : .neutral))
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}
