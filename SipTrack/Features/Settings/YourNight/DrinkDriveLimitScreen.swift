import SwiftUI

// MARK: - Drink-drive limit

/// Country, driver type and the drink-drive limit they give, or a limit chosen by hand when
/// no country is set, and whether to look for the country on launch. Each choice saves at
/// once.
struct DrinkDriveLimitScreen: View {
    @EnvironmentObject private var appState: AppState

    private var profile: UserProfile { appState.userProfile }

    var body: some View {
        SettingsScrollPage("Drink-drive limit") {
            SettingsSection {
                countryRow
                driverTypeRow
                if let country = LegalBACLimits.find(profile.countryCode) {
                    resolvedLimitRow(country)
                } else {
                    manualLimitRow
                }
            } footer: {
                if let note = LegalBACLimits.find(profile.countryCode)?.note {
                    Text(note)
                } else if LegalBACLimits.find(profile.countryCode) == nil {
                    Text("Pick a country above to auto-apply the local limit.")
                }
            }
            SettingsSection {
                SettingsToggleRow("Detect my country",
                                  subtitle: "When you open Tracksip in another country, offer to switch to its limit.",
                                  isOn: detectCountryBinding)
            }
        }
    }

    private var countryRow: some View {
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
                    Text("\(c.flagEmoji)  \(c.name)   \(String(format: "%.2f%%", c.general))")
                }
            }
        } label: {
            DSListRow("Country", size: .compact, accessory: .symbol("chevron.up.chevron.down"), trailing: {
                if let c = LegalBACLimits.find(profile.countryCode) {
                    DSListValue("\(c.flagEmoji) \(c.name)")
                        .lineLimit(1)
                } else {
                    DSListValue("Not set")
                }
            })
        }
        .buttonStyle(.dsListRow)
    }

    private var driverTypeRow: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text("Driver type")
                .dsText(.body, weight: .medium)
                .foregroundStyle(DSColor.textPrimary)
            DSSegmentedControl(selection: driverBinding,
                               segments: DriverType.allCases.map { (value: $0, title: $0.displayName) })
            Text(profile.driverType.sub)
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
    }

    private var driverBinding: Binding<DriverType> {
        Binding(
            get: { profile.driverType },
            set: { driver in appState.updateSetting { $0.driverType = driver } }
        )
    }

    private func resolvedLimitRow(_ country: LegalBACLimit) -> some View {
        let resolved = country.limit(for: profile.driverType)
        return DSListRow("Your limit", size: .compact, trailing: {
            DSListValue(resolved == 0 ? "Zero tolerance" : String(format: "%.2f%% BAC", resolved))
        })
        .accessibilityElement(children: .combine)
    }

    private var manualLimitRow: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text("BAC limit")
                .dsText(.body, weight: .medium)
                .foregroundStyle(DSColor.textPrimary)
            DSSegmentedControl(selection: manualLimitBinding,
                               segments: Self.manualLimits.map { (value: $0, title: String(format: "%.2f%%", $0)) })
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
    }

    /// The limits that can be chosen by hand, as the old picker offered them.
    private static let manualLimits: [Double] = [0.00, 0.02, 0.03, 0.05, 0.08]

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
