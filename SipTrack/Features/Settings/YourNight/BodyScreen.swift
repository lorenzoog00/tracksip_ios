import SwiftUI

// MARK: - Your body

/// Sex, weight, height and birth year: what the alcohol estimate is worked out from. The
/// sex saves at once; the number fields save when they're left, through the limits the old
/// Save Changes applied.
struct BodyScreen: View {
    @EnvironmentObject private var appState: AppState

    enum Field: Hashable, CaseIterable { case weight, height, birthYear }

    @FocusState private var focused: Field?
    @State private var weightStr = ""
    @State private var heightStr = ""
    @State private var birthYearStr = ""
    /// The focused field's text when it was tapped. Leaving it saves only if it was typed
    /// in since (`BodyFieldRules.shouldCommit`).
    @State private var textAtFocus = ""
    /// Why the last number typed wasn't saved.
    @State private var fieldError: String?

    var body: some View {
        SettingsScrollPage("Your body") {
            SettingsSection {
                sexRow
                numberRow("Weight", unit: "kg", text: $weightStr, placeholder: "70", field: .weight)
                numberRow("Height", unit: "cm", text: $heightStr, placeholder: "175", field: .height, optional: true)
                numberRow("Birth year", unit: nil, text: $birthYearStr, placeholder: "1995", field: .birthYear,
                          optional: true)
            } footer: {
                if let fieldError {
                    Text(fieldError)
                        .foregroundStyle(DSColor.danger)
                } else {
                    Text("Tracksip works out your blood alcohol from these.")
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = nil }
                    .foregroundStyle(DSColor.textPrimary)
            }
        }
        .onAppear { loadFields() }
        // Leaving a field (Done, another field, a scroll) saves it.
        .onChange(of: focused) { left, entered in
            if let left { commit(left) }
            if let entered { textAtFocus = text(entered) }
        }
        .onDisappear {
            if let field = focused { commit(field) }
        }
        // Settings is on both tabs, and each keeps its page: a value saved on the other
        // one shows here too, unless that field is being typed in.
        .onChange(of: appState.userProfile.weightKg) { _, _ in reload(.weight) }
        .onChange(of: appState.userProfile.heightCm) { _, _ in reload(.height) }
        .onChange(of: appState.userProfile.birthYear) { _, _ in reload(.birthYear) }
    }

    private var sexRow: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text("Biological sex")
                .dsText(.body, weight: .medium)
                .foregroundStyle(DSColor.textPrimary)
            DSSegmentedControl(selection: sexBinding,
                               segments: Sex.allCases.map { (value: $0, title: $0.rawValue) })
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
    }

    private var sexBinding: Binding<Sex> {
        Binding(
            get: { appState.userProfile.sex },
            set: { sex in appState.updateSetting { $0.sex = sex } }
        )
    }

    private func numberRow(_ label: String, unit: String?, text: Binding<String>, placeholder: String,
                           field: Field, optional: Bool = false) -> some View {
        DSListRow(label, subtitle: optional ? Text("Optional") : nil, trailing: {
            HStack(spacing: DSSpacing.xs) {
                TextField(placeholder, text: text)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .focused($focused, equals: field)
                    .dsText(.body)
                    .monospacedDigit()
                    .foregroundStyle(DSColor.textPrimary)
                    .accessibilityLabel(label)
                if let unit {
                    Text(unit)
                        .dsText(.body)
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
        })
    }

    // MARK: Saving the number fields

    private static func wholeText(_ value: Double) -> String { "\(Int(value))" }

    /// The saved value as its field shows it.
    private func savedText(_ field: Field) -> String {
        let p = appState.userProfile
        switch field {
        case .weight: return Self.wholeText(p.weightKg)
        case .height: return p.heightCm.map { Self.wholeText($0) } ?? ""
        case .birthYear: return p.birthYear.map { "\($0)" } ?? ""
        }
    }

    private func text(_ field: Field) -> String {
        switch field {
        case .weight: return weightStr
        case .height: return heightStr
        case .birthYear: return birthYearStr
        }
    }

    private func setText(_ text: String, for field: Field) {
        switch field {
        case .weight: weightStr = text
        case .height: heightStr = text
        case .birthYear: birthYearStr = text
        }
    }

    private func loadFields() {
        for field in Field.allCases {
            setText(savedText(field), for: field)
        }
    }

    /// The saved value changed: show it, unless the field is being typed in.
    private func reload(_ field: Field) {
        guard focused != field else { return }
        setText(savedText(field), for: field)
    }

    private func commit(_ field: Field) {
        // Left as it was tapped, or as it is saved: nothing to save, even when the saved
        // weight has decimals, or the page's copy is older than the saved value.
        guard BodyFieldRules.shouldCommit(text: text(field), atFocus: textAtFocus,
                                          saved: savedText(field)) else { return }
        switch field {
        case .weight: commitWeight()
        case .height: commitHeight()
        case .birthYear: commitBirthYear()
        }
    }

    private func commitWeight() {
        let saved = appState.userProfile.weightKg
        guard let weight = BodyFieldRules.weight(weightStr) else {
            fieldError = "Weight must be between 30 and 300 kg."
            weightStr = Self.wholeText(saved)
            return
        }
        fieldError = nil
        appState.updateSetting { $0.weightKg = weight }
        weightStr = Self.wholeText(weight)
    }

    private func commitHeight() {
        switch BodyFieldRules.height(heightStr) {
        case .value(let height):
            fieldError = nil
            appState.updateSetting { $0.heightCm = height }
        case .cleared:
            fieldError = nil
            appState.updateSetting { $0.heightCm = nil }
        case .rejected:
            fieldError = "Height must be between 100 and 250 cm."
            heightStr = savedText(.height)
        }
    }

    private func commitBirthYear() {
        let currentYear = Calendar.current.component(.year, from: Date())
        switch BodyFieldRules.birthYear(birthYearStr, currentYear: currentYear) {
        case .value(let year):
            fieldError = nil
            appState.updateSetting { $0.birthYear = year }
        case .cleared:
            fieldError = nil
            appState.updateSetting { $0.birthYear = nil }
        case .rejected:
            fieldError = "Birth year must be between 1901 and \(currentYear - 1)."
            birthYearStr = savedText(.birthYear)
        }
    }
}

/// What typing into a number field on Your body means once the field is left.
enum FieldCommit<Value: Equatable>: Equatable {
    case value(Value)
    /// Left empty: an optional field goes back to not set.
    case cleared
    /// Not a value the field takes; the saved one stays.
    case rejected
}

/// The same limits the old Save Changes applied, now checked when a field is left, so a
/// half-typed number is never saved.
enum BodyFieldRules {
    /// Whether leaving a field saves it: only when it was typed in since it was tapped, and
    /// now differs from what's saved. Settings is open on both tabs at once, so a page's
    /// copy can be older than the saved value; tapping in and out must not write it back.
    static func shouldCommit(text: String, atFocus: String, saved: String) -> Bool {
        text != atFocus && text != saved
    }

    static func weight(_ text: String) -> Double? {
        guard let weight = Double(text), weight >= 30, weight <= 300 else { return nil }
        return weight
    }

    static func height(_ text: String) -> FieldCommit<Double> {
        if text.isEmpty { return .cleared }
        guard let height = Double(text), height >= 100, height <= 250 else { return .rejected }
        return .value(height)
    }

    static func birthYear(_ text: String, currentYear: Int) -> FieldCommit<Int> {
        if text.isEmpty { return .cleared }
        guard let year = Int(text), year > 1900, year < currentYear else { return .rejected }
        return .value(year)
    }
}
