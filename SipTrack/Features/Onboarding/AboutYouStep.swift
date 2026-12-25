import SwiftUI

/// Step 2, "About you": sex and weight, with height and birth year behind a row. Continue
/// stays off until the weight is one the estimate can use.
struct AboutYouStep: View {
    @Binding var entry: AboutYouEntry
    let onContinue: () -> Void

    @FocusState private var focus: AboutYouEntry.Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation { reduceMotion ? DSMotion.fade : DSMotion.settle }
    private var currentYear: Int { Calendar.current.component(.year, from: Date()) }

    var body: some View {
        OnboardingStepLayout(String(localized: "About you"),
                             message: String(localized: "Your weight and sex set how your level is estimated.")) {
            VStack(alignment: .leading, spacing: DSSpacing.m) {
                labelled(String(localized: "Biological sex")) { sexMenu }
                numberField(String(localized: "Weight"), prompt: String(localized: "e.g. 70"), unit: "kg", field: .weight, text: $entry.weight)
                if entry.showsMore {
                    numberField(String(localized: "Height · optional"), prompt: String(localized: "e.g. 175"), unit: "cm", field: .height,
                                text: $entry.height)
                    numberField(String(localized: "Birth year · optional"), prompt: String(localized: "e.g. 1995"), unit: nil, field: .birthYear,
                                text: $entry.birthYear)
                } else {
                    DSListGroup {
                        Button {
                            entry.showsMore = true
                        } label: {
                            DSListRow(String(localized: "Add height and birth year"),
                                      subtitle: Text("Optional. They make the estimate a little closer."),
                                      subtitleLineLimit: nil, accessory: .chevron)
                        }
                        .buttonStyle(.dsListRow)
                    }
                }
            }
            .animation(motion, value: entry.showsMore)
            // Leaving a field is what shows its problem, and going back to it what hides it.
            .animation(motion, value: focus)
        } footer: {
            Button("Continue") {
                focus = nil
                onContinue()
            }
            .buttonStyle(.dsPrimary)
            .disabled(!entry.isValid(currentYear: currentYear))
        }
    }

    private func labelled<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text(label)
                .dsText(.footnote, weight: .medium)
                .foregroundStyle(DSColor.textSecondary)
            content()
        }
    }

    private var sexMenu: some View {
        Menu {
            Picker("Biological sex", selection: $entry.sex) {
                ForEach(Sex.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
            }
        } label: {
            HStack(spacing: DSSpacing.xs) {
                Text(LocalizedStringKey(entry.sex.rawValue))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down")
                    .dsText(.footnote, weight: .semibold)
                    .foregroundStyle(DSColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .onboardingField()
        }
        .accessibilityLabel("Biological sex")
        .accessibilityValue(Text(LocalizedStringKey(entry.sex.rawValue)))
    }

    /// A field with its unit, and what is wrong with it once it is left, so "7" on the way
    /// to "70" isn't called wrong.
    private func numberField(_ label: String, prompt: String, unit: String?, field: AboutYouEntry.Field,
                             text: Binding<String>) -> some View {
        let problem = focus == field ? nil : entry.problem(with: field, currentYear: currentYear)
        return labelled(label) {
            HStack(spacing: DSSpacing.xs) {
                TextField(prompt, text: text)
                    .keyboardType(field == .weight ? .decimalPad : .numberPad)
                    .focused($focus, equals: field)
                if let unit {
                    Text(unit)
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
            .onboardingField(invalid: problem != nil)
            if let problem { OnboardingFieldError(problem) }
        }
    }
}
