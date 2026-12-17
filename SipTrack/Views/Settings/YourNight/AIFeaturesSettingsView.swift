import SwiftUI
import UIKit

// MARK: - AI features

/// One switch for every AI report, what it includes, and what it sends where. All the
/// "Enable AI reports" links and Getting Started's AI step land here.
struct AIFeaturesSettingsView: View {
    @EnvironmentObject var appState: AppState
    private let guideTarget: ProfileGuideTarget?

    init(guideTarget: ProfileGuideTarget? = nil) {
        self.guideTarget = guideTarget
    }

    /// Saved at once: on generates the reports due, off cancels morning notifications.
    private var aiReportsBinding: Binding<Bool> {
        Binding(
            get: { appState.userProfile.aiReportsEnabled == true },
            set: { appState.setAIReportsEnabled($0) }
        )
    }

    var body: some View {
        List {
            heroSection
            Section {
                if guideTarget == .analysis {
                    SettingsGuideHint(title: "Read what data is shared, then turn on AI reports if you want them.")
                        .id(ProfileGuideTarget.analysis)
                }
                SettingsSwitch(title: "AI reports", isOn: aiReportsBinding, emphasized: true)
                    .guideHighlight(guideTarget == .analysis)
            }
            .settingsRows()
            includedSection
        }
        .settingsList()
        .navigationTitle("AI features")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var heroSection: some View {
        Section {
            VStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(AppColors.accent)
                    .frame(width: 64, height: 64)
                    .background(SettingsStyle.goldTile, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityHidden(true)
                Text("Reports written for you")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(AppColors.text)
                    .accessibilityAddTraits(.isHeader)
                Text("A short read after each night, a coach every week and month, and a plan for the morning after.")
                    .font(.subheadline)
                    .foregroundStyle(AppColors.textSecondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .listRowBackground(Color.clear)
    }

    private var includedSection: some View {
        Section {
            includedRow("Night report", detail: "After each night you end")
            includedRow("Weekly & monthly coach", detail: "Patterns across your nights")
            includedRow("Morning plan & check-in", detail: "A reminder the morning after")
        } header: {
            Text("Included")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("When this is on, your drink logs, BAC estimates, body measurements, night details and how you feel the morning after are sent to Anthropic to write your reports. Reports may be made automatically. You can turn this off at any time. AI reports can be wrong and are not medical advice.")
                Link("Anthropic Privacy Policy", destination: SettingsLinks.anthropicPrivacy)
                    .foregroundStyle(AppColors.accent)
            }
            .padding(.top, 4)
        }
        .settingsRows()
    }

    private func includedRow(_ title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark")
                .font(.body.weight(.bold))
                .foregroundStyle(SettingsStyle.switchTint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(AppColors.text)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(AppColors.textSecondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
