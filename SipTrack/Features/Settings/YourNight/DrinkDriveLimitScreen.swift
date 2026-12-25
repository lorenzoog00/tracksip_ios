import SwiftUI

// MARK: - Drink-drive limit

/// Country, driver type and the drink-drive limit they give, or a limit chosen by hand when
/// no country is set, and whether to look for the country on launch. Each choice saves at
/// once.
struct DrinkDriveLimitScreen: View {
    @Environment(ProfileStore.self) private var profileStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var profile: UserProfile { profileStore.userProfile }

    var body: some View {
        SettingsScrollPage(String(localized: "Drink-drive limit")) {
            SettingsSection {
                countryRow
                DSPickerRow(String(localized: "Driver type"), selection: profileStore.binding(\.driverType),
                                  segments: DriverType.allCases.map { (value: $0, title: $0.displayName) },
                                  note: profile.driverType.sub)
                if let country = LegalBACLimits.find(profile.countryCode) {
                    resolvedLimitRow(country)
                } else {
                    DSPickerRow(String(localized: "BAC limit"), selection: profileStore.binding(\.bacLimit),
                                      segments: LegalBACLimits.manualChoices.map { (value: $0, title: BACFormat.percent($0, .limit)) })
                }
            } footer: {
                if let note = LegalBACLimits.find(profile.countryCode)?.note {
                    Text(note)
                } else if LegalBACLimits.find(profile.countryCode) == nil {
                    Text("Pick a country above to auto-apply the local limit.")
                }
            }
            SettingsSection {
                DSToggleRow(String(localized: "Detect my country"),
                                  subtitle: String(localized: "When you open Tracksip in another country, offer to switch to its limit."),
                                  isOn: detectCountryBinding)
            }
        }
        // On the page: the limit's row changes height, and what is under it follows.
        .animation(reduceMotion ? DSMotion.fade : DSMotion.travel, value: profile.countryCode)
    }

    private var countryRow: some View {
        Menu {
            Button {
                profileStore.updateSetting { $0.countryCode = nil }
            } label: {
                Label("Not set", systemImage: "globe")
            }
            Divider()
            ForEach(LegalBACLimits.all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { c in
                Button {
                    profileStore.updateSetting { $0.countryCode = c.countryCode }
                } label: {
                    Text("\(c.flagEmoji)  \(c.name)   \(BACFormat.percent(c.general, .limit))")
                }
            }
        } label: {
            DSListRow(String(localized: "Country"), size: .compact, accessory: .symbol("chevron.up.chevron.down"), trailing: {
                if let c = LegalBACLimits.find(profile.countryCode) {
                    DSListValue("\(c.flagEmoji) \(c.name)")
                        .lineLimit(1)
                } else {
                    DSListValue(String(localized: "Not set"))
                }
            })
        }
        .buttonStyle(.dsListRow)
    }

    private func resolvedLimitRow(_ country: LegalBACLimit) -> some View {
        let resolved = country.limit(for: profile.driverType)
        return DSListRow(String(localized: "Your limit"), size: .compact, trailing: {
            DSListValue(resolved == 0 ? String(localized: "Zero tolerance") : String(localized: "\(BACFormat.percent(resolved, .limit)) BAC"))
        })
        .accessibilityElement(children: .combine)
    }

    /// The inverse of `countryDetectionDisabled`, which "Don't check again" on the
    /// detected-country sheet sets.
    private var detectCountryBinding: Binding<Bool> {
        Binding(get: { !profile.countryDetectionDisabled },
                set: { on in profileStore.updateSetting { $0.countryDetectionDisabled = !on } })
    }
}
