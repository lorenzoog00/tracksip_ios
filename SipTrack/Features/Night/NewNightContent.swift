import SwiftUI

/// The New Night sheet: where the person is and their drink-drive limit, the night's name,
/// Driving Mode, Incognito, tonight's ceiling and how full their stomach is, over Start Night.
struct NewNightContent: View {
    struct Model {
        /// The country the limits come from; nil when none is set.
        var country: Country?
        /// A night is already running: Start Night is off and says why.
        var hasActiveNight = false
        /// Getting Started opened the sheet: Start Night is ringed and pointed at.
        var isGuided = false

        struct Country {
            var flag: String
            var name: String
            var driver: String
            var driverIcon: String
            /// "0.08%", for the driver's tier.
            var limit: String
            /// Zero tolerance: the limit reads in red.
            var isZeroTolerance: Bool
            var note: String?
        }
    }

    struct Actions {
        var changeCountry: () -> Void
        var start: () -> Void
    }

    let model: Model
    @Binding var draft: NewNightDraft
    let actions: Actions
    @FocusState private var nameFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let country = model.country {
                        countryRow(country)
                    }
                    DSSectionLabel(String(localized: "Event name (optional)"))
                    DSListGroup { nameField }
                    DSSectionLabel(String(localized: "Tonight"))
                    DSListGroup {
                        DSToggleRow(String(localized: "Driving Mode"), subtitle: String(localized: "Warnings when approaching your BAC limit"),
                                    icon: "car.fill", isOn: $draft.drivingMode)
                        if draft.drivingMode {
                            drivingLimit
                        }
                        DSToggleRow(String(localized: "Incognito"), subtitle: String(localized: "Friends won't see this night"), icon: "eyeglasses",
                                    isOn: $draft.incognito)
                    }
                    if !draft.drivingMode {
                        NightCeilingMeter(targetBAC: $draft.targetBAC)
                            .dsCard()
                            .padding(.top, DSSpacing.m)
                    }
                    DSSectionLabel(String(localized: "How full is your stomach?"))
                    stomach
                    if model.hasActiveNight {
                        activeNightNotice
                            .padding(.top, DSSpacing.m)
                    }
                }
                // Whatever adds or takes a row moves everything under it, so the whole column.
                .animation(reduceMotion ? nil : DSMotion.settle, value: [draft.drivingMode, draft.useCountryLimit, draft.targetBAC == nil])
                .dsScreenColumn()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: draft.drivingMode) { _, isOn in
                if isOn { draft.targetBAC = nil }
            }
            startButton
        }
        .background(DSColor.background)
    }

    // MARK: - Rows

    private func countryRow(_ country: Model.Country) -> some View {
        DSListGroup {
            Button(action: actions.changeCountry) {
                DSListRow(String(localized: "Located in \(country.name)"), subtitle: countrySubtitle(country), subtitleLineLimit: 3,
                          accessory: .chevron, leading: {
                    Text(country.flag)
                        .dsText(.largeTitle)
                        .accessibilityHidden(true)
                })
            }
            .buttonStyle(.dsListRow)
            .accessibilityHint("Change country or driver type")
        }
    }

    private func countrySubtitle(_ country: Model.Country) -> Text {
        let limit = Text("drive limit \(country.limit)")
            .foregroundStyle(country.isZeroTolerance ? DSColor.danger : DSColor.textSecondary)
        let line = Text("\(Image(systemName: country.driverIcon)) \(country.driver) · ") + limit
        guard let note = country.note else { return line }
        return line + Text("\n\(note)").foregroundStyle(DSColor.textTertiary)
    }

    private var nameField: some View {
        TextField("e.g. Friday Rooftop", text: $draft.name)
            .focused($nameFocused)
            .submitLabel(.done)
            .onSubmit { nameFocused = false }
            .dsText(.body, color: DSColor.textPrimary)
            .padding(.horizontal, DSSpacing.m)
            .frame(minHeight: DSSize.rowCompact)
    }

    /// The limit a driving night warns at: the country's, or one picked for this night.
    private var drivingLimit: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let country = model.country {
                Toggle(isOn: $draft.useCountryLimit) {
                    HStack(spacing: DSSpacing.xs) {
                        Text("Use \(country.flag) \(country.name)'s limit")
                            .dsText(.body, weight: .medium, color: DSColor.textPrimary)
                        Spacer(minLength: DSSpacing.xs)
                        Text(country.limit)
                            .dsNumber(.body, weight: .semibold,
                                      color: country.isZeroTolerance ? DSColor.danger : DSColor.textSecondary)
                    }
                }
                .tint(DSColor.success)
                .padding(.horizontal, DSSpacing.m)
                .frame(minHeight: DSSize.rowCompact)
            }
            if !draft.useCountryLimit || model.country == nil {
                DSPickerRow(String(localized: "BAC limit"), selection: $draft.manualLimit,
                            segments: LegalBACLimits.manualChoices.map { (value: $0, title: BACFormat.percent($0, .limit)) })
            }
            Text(drivingNote)
                .dsText(.footnote, color: DSColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, DSSpacing.m)
                .padding(.bottom, DSSpacing.s)
        }
    }

    private var drivingNote: String {
        guard model.country != nil else {
            return String(localized: "Set your country in Settings so we can auto-apply the local drink-drive limit.")
        }
        return draft.useCountryLimit
            ? String(localized: "Auto-applied from your country and driver tier.")
            : String(localized: "Manual override — used only for this night.")
    }

    private var stomach: some View {
        DSListGroup {
            ForEach([StomachState.empty, .snack, .fullMeal], id: \.self) { state in
                let isOn = draft.stomachState == state
                Button { draft.stomachState = state } label: {
                    DSListRow(state.displayName, size: .compact, titleWeight: isOn ? .semibold : .medium,
                              accessory: isOn ? .symbol("checkmark") : .none, leading: {
                        Text(state.emoji)
                            .dsText(.title)
                            .accessibilityHidden(true)
                    })
                }
                .buttonStyle(.dsListRow)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private var activeNightNotice: some View {
        Label("You already have an active night. End it first.", systemImage: "exclamationmark.triangle.fill")
            .dsText(.body, color: DSColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
    }

    // MARK: - Start

    /// Outside the scroll view, so the keyboard can't push the form off the top.
    private var startButton: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            if model.isGuided && !model.hasActiveNight {
                Label("Tap Start Night when you're ready to begin tracking.", systemImage: "arrow.down")
                    .dsText(.footnote, weight: .semibold, color: DSColor.accent)
            }
            Button("Start Night", action: actions.start)
                .buttonStyle(.dsPrimary)
                .disabled(model.hasActiveNight)
                .guideHighlight(model.isGuided && !model.hasActiveNight, radius: DSRadius.control)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .background(DSColor.background)
        .overlay(alignment: .top) { DSSeparator() }
    }
}

/// What the New Night sheet has set so far.
struct NewNightDraft: Equatable {
    var name = ""
    var drivingMode = false
    /// On a driving night with a country set: warn at the country's limit, not `manualLimit`.
    var useCountryLimit = true
    var manualLimit = 0.08
    var targetBAC: Double?
    var stomachState: StomachState = .empty
    var incognito = false

    /// The profile's limit, each time the sheet shows since the country can change behind
    /// it, and on the first time whether nights start incognito.
    mutating func seed(from profile: UserProfile, firstTime: Bool) {
        manualLimit = profile.legalBACLimit.map { $0.limit(for: profile.driverType) } ?? profile.bacLimit
        if firstTime { incognito = profile.incognitoByDefault }
    }

    /// The night to start. `countryLimit` is the country's limit for the driver, if one is set.
    func start(countryLimit: Double?) -> NightStart {
        let limit = useCountryLimit ? (countryLimit ?? manualLimit) : manualLimit
        return NightStart(name: name.isEmpty ? nil : name, drivingMode: drivingMode,
                          bacLimit: drivingMode ? limit : nil, targetBAC: targetBAC,
                          stomachState: stomachState, incognito: incognito)
    }
}
