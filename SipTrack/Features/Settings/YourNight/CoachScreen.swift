import SwiftUI

// MARK: - Coach & reports

/// One switch for every written report, what it includes, and what it sends where. All the
/// "Enable AI reports" links and Getting Started's AI step land here.
struct CoachScreen: View {
    @Environment(ProfileStore.self) private var profileStore
    private let guideTarget: ProfileGuideTarget?

    init(guideTarget: ProfileGuideTarget? = nil) {
        self.guideTarget = guideTarget
    }

    /// Saved at once: on generates the reports due, off cancels morning notifications.
    private var reportsBinding: Binding<Bool> {
        Binding(get: { profileStore.userProfile.aiReportsEnabled == true }, set: { profileStore.setAIReportsEnabled($0) })
    }

    var body: some View {
        SettingsScrollPage(String(localized: "Coach & reports")) {
            SettingsSection {
                if guideTarget == .analysis {
                    SettingsGuideHint(String(localized: "Read what data is shared, then turn on AI reports if you want them."))
                }
                DSToggleRow(String(localized: "AI reports"),
                                  subtitle: String(localized: "A short read after each night, a coach every week and month, and a plan for the morning after."),
                                  icon: "sparkles", isOn: reportsBinding)
                    .settingsGuideHighlight(guideTarget == .analysis)
            }
            SettingsSection(String(localized: "Included")) {
                includedRow(String(localized: "Night report"), detail: String(localized: "After each night you end"), icon: "moon.fill")
                includedRow(String(localized: "Weekly & monthly coach"), detail: String(localized: "Patterns across your nights"), icon: "calendar")
                includedRow(String(localized: "Morning plan & check-in"), detail: String(localized: "A reminder the morning after"), icon: "sunrise.fill")
            } footer: {
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    Text("When this is on, your drink logs, BAC estimates, body measurements, night details and how you feel the morning after are sent to Anthropic to write your reports. Reports may be made automatically. You can turn this off at any time. AI reports can be wrong and are not medical advice.")
                    Link("Anthropic Privacy Policy", destination: SettingsLinks.anthropicPrivacy)
                        .dsText(.footnote, weight: .semibold)
                        .foregroundStyle(DSColor.textPrimary)
                }
            }
        }
    }

    private func includedRow(_ title: String, detail: String, icon: String) -> some View {
        DSListRow(title, subtitle: Text(detail), leading: {
            DSIconTile(systemName: icon)
        })
        .accessibilityElement(children: .combine)
    }
}
