import SwiftUI

/// Shown the first time CoreLocation places the person in a country other than the stored
/// one (or when none is set yet). Two kinds: a country with drink-drive limits on file,
/// offered with all three of them, and one without, shown as information only. It scrolls
/// when it does not fit, as at a large text size in the half-height sheet.
struct CountryDetectedSheet: View {
    let result: CountryDetectionResult
    let currentCountry: LegalBACLimit?
    let driverType: DriverType
    let onApply: (LegalBACLimit) -> Void
    let onKeepMine: () -> Void
    let onDontAskAgain: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(maxWidth: .infinity)
        .background(DSColor.background.ignoresSafeArea())
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: DSSpacing.m) {
            header
            switch result {
            case .matched(let country):
                matched(country)
            case .unknownCountry(let code, let name):
                unknown(code: code, name: name)
            }
        }
        .padding(.horizontal, DSSpacing.l)
        .padding(.top, DSSpacing.l)
        .padding(.bottom, DSSpacing.m)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            DSIconTile(systemName: "location.fill")
            OnboardingHeading(title: "We checked your location",
                              message: "So we can apply the right drink-drive limit for where you are.")
        }
    }

    // MARK: - A country with limits on file

    private func matched(_ country: LegalBACLimit) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.m) {
            DSListGroup {
                CountryRow(flag: country.flagEmoji, name: country.name,
                           detail: Text("\(Image(systemName: driverType.icon)) \(driverType.displayName)"),
                           note: country.note)
            }
            DSListGroup {
                limitRow("General", icon: "car.fill", value: country.general, mine: driverType == .general)
                limitRow("Novice / Learner", icon: "graduationcap.fill", value: country.novice,
                         mine: driverType == .novice)
                limitRow("Commercial", icon: "truck.box.fill", value: country.commercial,
                         mine: driverType == .commercial)
            }
            Label("BAC % limits per WHO and national legislation.", systemImage: "info.circle")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: DSSpacing.xs) {
                Button("Apply \(country.name)'s limit") { onApply(country) }
                    .buttonStyle(.dsPrimary)
                if let current = currentCountry, current.countryCode != country.countryCode {
                    Button("Keep \(current.flagEmoji) \(current.name)", action: onKeepMine)
                        .buttonStyle(.dsSecondary)
                } else {
                    Button("Not now", action: onKeepMine)
                        .buttonStyle(.dsSecondary)
                }
                dontCheckAgain
            }
        }
    }

    private func limitRow(_ label: String, icon: String, value: Double, mine: Bool) -> some View {
        DSListRow(label, subtitle: mine ? Text("Your driver type") : nil, size: .compact,
                  titleWeight: mine ? .semibold : .medium, leading: {
            DSIconTile(systemName: icon)
        }, trailing: {
            // A zero limit is zero tolerance: the one value drawn in red.
            Text(String(format: "%.2f%%", value))
                .dsText(.body, weight: .semibold)
                .monospacedDigit()
                .foregroundStyle(value == 0 ? DSColor.danger : DSColor.textPrimary)
        })
    }

    // MARK: - A country with no limits on file

    private func unknown(code: String, name: String) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.m) {
            DSListGroup {
                CountryRow(flag: Self.flagEmoji(for: code), name: name,
                           detail: Text("No drink-drive data on file").foregroundStyle(DSColor.danger),
                           note: nil)
            }
            Text("We don't have the legal BAC limit for \(name) yet. Keep using your saved limit, or set one manually in Settings.")
                .dsText(.body)
                .foregroundStyle(DSColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: DSSpacing.xs) {
                Button("Got it", action: onKeepMine)
                    .buttonStyle(.dsPrimary)
                dontCheckAgain
            }
        }
    }

    private var dontCheckAgain: some View {
        OnboardingTextButton("Don't check again", action: onDontAskAgain)
    }

    private static func flagEmoji(for code: String) -> String {
        code.uppercased().unicodeScalars.compactMap { scalar -> String? in
            guard scalar.value >= 65, scalar.value <= 90 else { return nil }
            return UnicodeScalar(127397 + scalar.value).map { String($0) }
        }.joined()
    }
}

/// The country found: its flag, its name and a line under it.
private struct CountryRow: View {
    let flag: String
    let name: String
    let detail: Text
    let note: String?

    var body: some View {
        HStack(spacing: DSSpacing.s) {
            Text(flag)
                .dsText(.display)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(name)
                    .dsText(.title)
                    .foregroundStyle(DSColor.textPrimary)
                detail
                    .dsText(.footnote, weight: .medium)
                    .foregroundStyle(DSColor.textSecondary)
                if let note {
                    Text(note)
                        .dsText(.footnote)
                        .foregroundStyle(DSColor.textTertiary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .accessibilityElement(children: .combine)
    }
}
