import SwiftUI
import UIKit

/// The water reminders, a group of Notifications of their own: the nudges in the app, the
/// push reminders during a night, and how often they come. Getting Started's water step
/// lands here.
struct WaterRemindersSection: View {
    let numbers: NotificationNumbers
    let guideTarget: ProfileGuideTarget?
    @EnvironmentObject private var appState: AppState
    @Environment(SettingsEnvironment.self) private var settings
    @Environment(\.openURL) private var openURL

    @State private var checkingPermission = false
    @State private var permissionDenied = false

    /// On while the permission question is up, so the switch doesn't jump back mid-ask.
    private var pushRemindersOn: Bool {
        checkingPermission || appState.userProfile.waterReminderIntervalMinutes != nil
    }

    var body: some View {
        SettingsSection("Water reminders") {
            SettingsToggleRow("In the app",
                              subtitle: "Nudges to drink water between alcoholic drinks",
                              icon: "drop.fill",
                              isOn: appState.settingBinding(\.waterSuggestions))
            if guideTarget == .water {
                SettingsGuideHint("Turn on push reminders and choose the interval.")
                    .id(ProfileGuideTarget.water)
            }
            SettingsToggleRow("Push reminders",
                              subtitle: "Notify you if you haven't logged water during a night",
                              icon: "bell.badge.fill",
                              isOn: Binding(get: { pushRemindersOn }, set: { setPushReminders($0) }))
                .guideHighlight(guideTarget == .water && !pushRemindersOn)
                .disabled(checkingPermission)
            if guideTarget == .water && permissionDenied {
                permissionDeniedRow
            }
            if pushRemindersOn {
                intervalRow
                    .guideHighlight(guideTarget == .water)
            }
        }
    }

    /// On asks for notification permission first and saves only once it's granted.
    private func setPushReminders(_ on: Bool) {
        guard on else {
            appState.updateSetting { $0.waterReminderIntervalMinutes = nil }
            return
        }
        checkingPermission = true
        permissionDenied = false
        Task {
            let granted = await settings.requestNotifications()
            checkingPermission = false
            permissionDenied = !granted
            if granted {
                let minutes = numbers.waterInterval
                appState.updateSetting { $0.waterReminderIntervalMinutes = minutes }
            }
        }
    }

    private var permissionDeniedRow: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text("Allow Tracksip notifications in iPhone Settings, then try again.")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
            Button("Open iPhone Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.dsPill)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var intervalRow: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack(spacing: DSSpacing.xs) {
                Text("Remind me every")
                    .dsText(.body, weight: .medium)
                    .foregroundStyle(DSColor.textPrimary)
                Spacer(minLength: DSSpacing.xs)
                Text("\(numbers.waterInterval) min")
                    .dsText(.body)
                    .monospacedDigit()
                    .foregroundStyle(DSColor.textSecondary)
            }
            .accessibilityHidden(true)
            Slider(value: Binding(get: { Double(numbers.waterInterval) },
                                  set: { numbers.set(.waterInterval, to: Int($0)) }),
                   in: 10...60, step: 1)
                .tint(DSColor.water)
                .accessibilityLabel("Remind me every")
                .accessibilityValue("\(numbers.waterInterval) minutes")
            Text("During a night, logging water restarts this interval.")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
    }
}
