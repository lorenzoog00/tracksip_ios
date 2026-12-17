import SwiftUI

/// What the guided sign-up asks about the body, held by the flow so Back from the
/// disclaimer finds it as typed.
struct AboutYouEntry: Equatable {
    var sex: Sex = .male
    var weight = ""
    var height = ""
    var birthYear = ""
    /// Height and birth year are shown.
    var showsMore = false

    var weightKg: Double? { GuidedSetup.weightKg(weight) }
    var heightCm: Double? { GuidedSetup.heightCm(height) }

    func birthYearValue(currentYear: Int) -> Int? {
        GuidedSetup.birthYear(birthYear, currentYear: currentYear)
    }

    var heightValid: Bool { GuidedSetup.optionalEntryIsValid(height, hasValue: heightCm != nil) }

    func birthYearValid(currentYear: Int) -> Bool {
        GuidedSetup.optionalEntryIsValid(birthYear, hasValue: birthYearValue(currentYear: currentYear) != nil)
    }

    func isValid(currentYear: Int) -> Bool {
        weightKg != nil && heightValid && birthYearValid(currentYear: currentYear)
    }
}

/// Step 2, "About you": sex and weight, with height and birth year behind a row. Continue
/// stays off until the weight is one the estimate can use.
struct AboutYouStep: View {
    @Binding var entry: AboutYouEntry
    let onContinue: () -> Void

    @FocusState private var focus: Field?

    private enum Field { case weight, height, birthYear }

    private var currentYear: Int { Calendar.current.component(.year, from: Date()) }

    var body: some View {
        OnboardingStepLayout("About you",
                             message: "Your weight and sex set how your level is estimated.") {
            VStack(alignment: .leading, spacing: DSSpacing.m) {
                labelled("Biological sex") { sexMenu }
                labelled("Weight") {
                    numberField("e.g. 70", text: $entry.weight, unit: "kg", field: .weight,
                                invalid: weightError != nil)
                    if let weightError { OnboardingFieldError(weightError) }
                }
                if entry.showsMore {
                    labelled("Height · optional") {
                        numberField("e.g. 175", text: $entry.height, unit: "cm", field: .height,
                                    invalid: showsHeightError)
                        if showsHeightError { OnboardingFieldError("Enter a height between 100 and 250 cm.") }
                    }
                    labelled("Birth year · optional") {
                        numberField("e.g. 1995", text: $entry.birthYear, unit: nil, field: .birthYear,
                                    invalid: showsBirthYearError)
                        if showsBirthYearError { OnboardingFieldError("Enter a year like 1995.") }
                    }
                } else {
                    DSListGroup {
                        Button {
                            entry.showsMore = true
                        } label: {
                            DSListRow("Add height and birth year",
                                      subtitle: Text("Optional. They make the estimate a little closer."),
                                      subtitleLineLimit: nil, accessory: .chevron)
                        }
                        .buttonStyle(.dsListRow)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: entry.showsMore)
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
                ForEach(Sex.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        } label: {
            HStack(spacing: DSSpacing.xs) {
                Text(entry.sex.rawValue)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down")
                    .dsText(.footnote, weight: .semibold)
                    .foregroundStyle(DSColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .onboardingField()
        }
        .accessibilityLabel("Biological sex")
        .accessibilityValue(entry.sex.rawValue)
    }

    private func numberField(_ prompt: String, text: Binding<String>, unit: String?,
                             field: Field, invalid: Bool) -> some View {
        HStack(spacing: DSSpacing.xs) {
            TextField(prompt, text: text)
                .keyboardType(field == .weight ? .decimalPad : .numberPad)
                .focused($focus, equals: field)
            if let unit {
                Text(unit)
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
        .onboardingField(invalid: invalid)
    }

    // MARK: - Errors, once a field is left

    /// Only once the field is left, so "7" on the way to "70" isn't called wrong.
    private var weightError: String? {
        guard focus != .weight,
              !entry.weight.trimmingCharacters(in: .whitespaces).isEmpty,
              entry.weightKg == nil else { return nil }
        return "Enter a weight between 30 and 300 kg."
    }

    private var showsHeightError: Bool { focus != .height && !entry.heightValid }
    private var showsBirthYearError: Bool { focus != .birthYear && !entry.birthYearValid(currentYear: currentYear) }
}
