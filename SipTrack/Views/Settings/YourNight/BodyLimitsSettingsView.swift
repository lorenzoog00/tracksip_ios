import SwiftUI
import UIKit

// MARK: - Body & limits

/// Sex, weight, height and birth year, then the country, driver type and the limit
/// they give. Pickers save at once; the number fields save when they're left, through
/// the limits the old Save Changes applied.
struct BodyLimitsSettingsView: View {
    @EnvironmentObject var appState: AppState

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
        List {
            bodySection
            DrivingLimitSettingsSection()
        }
        .settingsList()
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Body & limits")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = nil }
                    .foregroundStyle(AppColors.accent)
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

    private var bodySection: some View {
        Section {
            sexRow
            numberRow("Weight", unit: "kg", text: $weightStr, placeholder: "70", field: .weight)
            numberRow("Height", unit: "cm", text: $heightStr, placeholder: "175", field: .height, optional: true)
            numberRow("Birth year", unit: nil, text: $birthYearStr, placeholder: "1995", field: .birthYear, optional: true)
        } header: {
            Text("Body")
        } footer: {
            if let fieldError {
                Text(fieldError)
                    .foregroundStyle(AppColors.danger)
            }
        }
        .settingsRows()
    }

    private var sexRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Biological sex")
                .foregroundStyle(AppColors.text)
            Picker("Biological sex", selection: sexBinding) {
                ForEach(Sex.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        .padding(.vertical, 6)
    }

    private var sexBinding: Binding<Sex> {
        Binding(
            get: { appState.userProfile.sex },
            set: { sex in appState.updateSetting { $0.sex = sex } }
        )
    }

    private func numberRow(_ label: String, unit: String?, text: Binding<String>, placeholder: String,
                           field: Field, optional: Bool = false) -> some View {
        HStack {
            Text(label + (optional ? " (optional)" : ""))
                .foregroundStyle(optional ? AppColors.textSecondary : AppColors.text)
            Spacer(minLength: 8)
            TextField(placeholder, text: text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .focused($focused, equals: field)
                .foregroundStyle(AppColors.text)
                .frame(width: 72)
                .accessibilityLabel(label)
            if let unit {
                Text(unit)
                    .foregroundStyle(AppColors.textSecondary)
            }
        }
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

/// Country, driver type and the drink-drive limit they give, or a manual limit when no
/// country is set, and whether to look for the country on launch. Each choice saves at once.
private struct DrivingLimitSettingsSection: View {
    @EnvironmentObject var appState: AppState

    private var profile: UserProfile { appState.userProfile }

    var body: some View {
        Section {
            countryRow
            driverTypeRow
            if let country = LegalBACLimits.find(profile.countryCode) {
                resolvedLimitRow(country)
            } else {
                manualLimitRow
            }
            SettingsSwitch(
                title: "Detect my country",
                subtitle: "When you open Tracksip in another country, offer to switch to its limit.",
                isOn: detectCountryBinding
            )
        } header: {
            Text("Country & driving")
        }
        .settingsRows()
    }

    private var countryRow: some View {
        HStack {
            Text("Country")
                .foregroundStyle(AppColors.text)
            Spacer(minLength: 8)
            Menu {
                Button {
                    appState.updateSetting { $0.countryCode = nil }
                } label: {
                    Label("Not set", systemImage: "globe")
                }
                Divider()
                ForEach(LegalBACLimits.all) { c in
                    Button {
                        appState.updateSetting { $0.countryCode = c.countryCode }
                    } label: {
                        HStack {
                            Text("\(c.flagEmoji)  \(c.name)")
                            Spacer()
                            Text(String(format: "%.2f%%", c.general))
                        }
                    }
                }
            } label: {
                countryMenuLabel
            }
        }
    }

    private var countryMenuLabel: some View {
        HStack(spacing: 6) {
            if let c = LegalBACLimits.find(profile.countryCode) {
                Text(c.flagEmoji)
                Text(c.name)
                    .foregroundStyle(AppColors.textSecondary)
            } else {
                Image(systemName: "globe")
                    .foregroundStyle(AppColors.textTertiary)
                Text("Not set")
                    .foregroundStyle(AppColors.textSecondary)
            }
            Image(systemName: "chevron.up.chevron.down")
                .font(.footnote)
                .foregroundStyle(SettingsStyle.chevron)
        }
    }

    private var driverTypeRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Driver type")
                .foregroundStyle(AppColors.text)
            HStack(spacing: 8) {
                ForEach(DriverType.allCases, id: \.self) { d in
                    driverButton(d)
                }
            }
            Text(profile.driverType.sub)
                .font(.footnote)
                .foregroundStyle(AppColors.textSecondary)
        }
        .padding(.vertical, 6)
    }

    private func driverButton(_ d: DriverType) -> some View {
        let selected = profile.driverType == d
        return Button {
            appState.updateSetting { $0.driverType = d }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: d.icon)
                    .font(.system(size: 17, weight: .semibold))
                Text(d.displayName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(selected ? SettingsStyle.tile : Color.clear)
            .foregroundStyle(selected ? AppColors.text : AppColors.textSecondary)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected ? AppColors.textSecondary : SettingsStyle.tile, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        // Plain, so each of the three takes its own taps inside the one row.
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func resolvedLimitRow(_ country: LegalBACLimit) -> some View {
        let resolved = country.limit(for: profile.driverType)
        let zero = resolved == 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: zero ? "nosign" : "checkmark.shield.fill")
                    .foregroundStyle(zero ? AppColors.danger : AppColors.textSecondary)
                    .accessibilityHidden(true)
                Text("Your drink-drive limit")
                    .foregroundStyle(AppColors.text)
                Spacer(minLength: 8)
                Text(zero ? "Zero tolerance" : String(format: "%.2f%% BAC", resolved))
                    .font(.body.monospacedDigit().weight(.semibold))
                    .foregroundStyle(zero ? AppColors.danger : AppColors.textSecondary)
            }
            if let note = country.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(AppColors.textSecondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var manualLimitRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("BAC limit")
                .foregroundStyle(AppColors.text)
            Picker("BAC limit", selection: manualLimitBinding) {
                Text("0.00%").tag(0.00)
                Text("0.02%").tag(0.02)
                Text("0.03%").tag(0.03)
                Text("0.05%").tag(0.05)
                Text("0.08%").tag(0.08)
            }
            .pickerStyle(.segmented)
            Text("Pick a country above to auto-apply the local limit.")
                .font(.footnote)
                .foregroundStyle(AppColors.textSecondary)
        }
        .padding(.vertical, 6)
    }

    private var manualLimitBinding: Binding<Double> {
        Binding(
            get: { profile.bacLimit },
            set: { limit in appState.updateSetting { $0.bacLimit = limit } }
        )
    }

    /// The inverse of `countryDetectionDisabled`, which "Don't check again" on the
    /// detected-country sheet sets.
    private var detectCountryBinding: Binding<Bool> {
        Binding(
            get: { !profile.countryDetectionDisabled },
            set: { on in appState.updateSetting { $0.countryDetectionDisabled = !on } }
        )
    }
}

/// What typing into a number field on Body & limits means once the field is left.
enum FieldCommit<Value: Equatable>: Equatable {
    case value(Value)
    /// Left empty: an optional field goes back to not set.
    case cleared
    /// Not a value the field takes; the saved one stays.
    case rejected
}

/// The same limits the old Save Changes applied, now checked when a field is left, so
/// a half-typed number is never saved.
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
