import SwiftUI

// MARK: - Your body

/// Sex, weight, height and birth year: what the alcohol estimate is worked out from. The
/// sex saves at once; the number fields save when they're left, through the limits the old
/// Save Changes applied.
struct BodyScreen: View {
    @Environment(ProfileStore.self) private var profileStore
    @Environment(\.playHaptic) private var playHaptic

    enum Field: Hashable, CaseIterable { case weight, height, birthYear }

    @FocusState private var focused: Field?
    /// Each field as typed. It follows the saved value while not being typed in.
    @State private var texts: [Field: String] = [:]
    /// The focused field's text when it was tapped. Leaving it saves only if it was typed
    /// in since (`BodyFieldRules.shouldCommit`).
    @State private var textAtFocus = ""
    /// Why the last number typed wasn't saved.
    @State private var fieldError: String?

    var body: some View {
        SettingsScrollPage(String(localized: "Your body")) {
            SettingsSection {
                DSPickerRow(String(localized: "Biological sex"), selection: profileStore.binding(\.sex),
                                  segments: Sex.allCases.map { (value: $0, title: String(localized: String.LocalizationValue($0.rawValue))) })
                numberRow(String(localized: "Weight"), unit: "kg", placeholder: "70", field: .weight)
                numberRow(String(localized: "Height"), unit: "cm", placeholder: "175", field: .height, optional: true)
                numberRow(String(localized: "Birth year"), unit: nil, placeholder: "1995", field: .birthYear, optional: true)
            } footer: {
                SettingsFooterText(text: String(localized: "Tracksip works out your blood alcohol from these."), error: fieldError)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = nil }
                    .foregroundStyle(DSColor.textPrimary)
            }
        }
        .onAppear {
            for field in Field.allCases { texts[field] = savedText(field) }
        }
        // Leaving a field (Done, another field, a scroll) saves it.
        .onChange(of: focused) { left, entered in
            if let left { commit(left) }
            if let entered { textAtFocus = texts[entered] ?? "" }
        }
        .onDisappear {
            if let field = focused { commit(field) }
        }
        // Settings is on both tabs, and each keeps its page: a value saved on the other
        // one shows here too, unless that field is being typed in.
        .onChange(of: profileStore.userProfile.weightKg) { _, _ in reload(.weight) }
        .onChange(of: profileStore.userProfile.heightCm) { _, _ in reload(.height) }
        .onChange(of: profileStore.userProfile.birthYear) { _, _ in reload(.birthYear) }
    }

    private func numberRow(_ label: String, unit: String?, placeholder: String, field: Field,
                           optional: Bool = false) -> some View {
        DSListRow(label, subtitle: optional ? Text("Optional") : nil, trailing: {
            HStack(spacing: DSSpacing.xs) {
                TextField(placeholder, text: Binding(get: { texts[field] ?? "" }, set: { texts[field] = $0 }))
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

    /// The saved value as its field shows it.
    private func savedText(_ field: Field) -> String {
        let p = profileStore.userProfile
        switch field {
        case .weight: return BodyFieldRules.wholeText(p.weightKg)
        case .height: return p.heightCm.map(BodyFieldRules.wholeText) ?? ""
        case .birthYear: return p.birthYear.map { "\($0)" } ?? ""
        }
    }

    /// The saved value changed: show it, unless the field is being typed in.
    private func reload(_ field: Field) {
        guard focused != field else { return }
        texts[field] = savedText(field)
    }

    private func commit(_ field: Field) {
        let text = texts[field] ?? ""
        // Left as it was tapped, or as it is saved: nothing to save, even when the saved
        // weight has decimals, or the page's copy is older than the saved value.
        guard BodyFieldRules.shouldCommit(text: text, atFocus: textAtFocus, saved: savedText(field)) else { return }
        let currentYear = Calendar.current.component(.year, from: Date())
        switch field {
        case .weight:
            let weight = BodyFieldRules.weight(text)
            let result: FieldCommit<Double> = weight.map { .value($0) } ?? .rejected
            save(result, field, currentYear: currentYear) { profile, kg in profile.weightKg = kg ?? profile.weightKg }
            if let weight { texts[.weight] = BodyFieldRules.wholeText(weight) }
        case .height:
            save(BodyFieldRules.height(text), field, currentYear: currentYear) { $0.heightCm = $1 }
        case .birthYear:
            save(BodyFieldRules.birthYear(text, currentYear: currentYear), field, currentYear: currentYear) {
                $0.birthYear = $1
            }
        }
    }

    /// Saves a value or a cleared field; a refused one puts the saved value back and says why.
    private func save<Value>(_ result: FieldCommit<Value>, _ field: Field, currentYear: Int,
                             _ apply: @escaping (inout UserProfile, Value?) -> Void) {
        switch result {
        case .value(let value):
            fieldError = nil
            profileStore.updateSetting { apply(&$0, value) }
        case .cleared:
            fieldError = nil
            profileStore.updateSetting { apply(&$0, nil) }
        case .rejected:
            playHaptic(.warning)
            fieldError = BodyFieldRules.refusal(field, currentYear: currentYear)
            texts[field] = savedText(field)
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

    /// Why a field's text wasn't saved, under the fields.
    static func refusal(_ field: BodyScreen.Field, currentYear: Int) -> String {
        switch field {
        case .weight: String(localized: "Weight must be between 30 and 300 kg.")
        case .height: String(localized: "Height must be between 100 and 250 cm.")
        case .birthYear: String(localized: "Birth year must be between 1901 and \(String(currentYear - 1)).")
        }
    }

    /// A saved number as its field shows it: whole, as the number pad types it.
    static func wholeText(_ value: Double) -> String { "\(Int(value))" }
}
