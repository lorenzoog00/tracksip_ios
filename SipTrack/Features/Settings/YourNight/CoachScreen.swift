import SwiftUI

// MARK: - Coach & reports

/// One switch for every written report, what it includes, and what it sends where. All the
/// "Enable AI reports" links and Getting Started's AI step land here.
struct CoachScreen: View {
    @EnvironmentObject private var appState: AppState
    private let guideTarget: ProfileGuideTarget?

    init(guideTarget: ProfileGuideTarget? = nil) {
        self.guideTarget = guideTarget
    }

    /// Saved at once: on generates the reports due, off cancels morning notifications.
    private var reportsBinding: Binding<Bool> {
        Binding(
            get: { appState.userProfile.aiReportsEnabled == true },
            set: { appState.setAIReportsEnabled($0) }
        )
    }

    var body: some View {
        SettingsPage("Coach & reports") {
            SettingsSection {
                if guideTarget == .analysis {
                    SettingsGuideHint("Read what data is shared, then turn on AI reports if you want them.")
                        .id(ProfileGuideTarget.analysis)
                }
                SettingsToggleRow("AI reports",
                                  subtitle: "A short read after each night, a coach every week and month, and a plan for the morning after.",
                                  icon: "sparkles", isOn: reportsBinding)
                    .guideHighlight(guideTarget == .analysis)
            }
            SettingsSection("Included") {
                includedRow("Night report", detail: "After each night you end", icon: "moon.fill")
                includedRow("Weekly & monthly coach", detail: "Patterns across your nights", icon: "calendar")
                includedRow("Morning plan & check-in", detail: "A reminder the morning after", icon: "sunrise.fill")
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
