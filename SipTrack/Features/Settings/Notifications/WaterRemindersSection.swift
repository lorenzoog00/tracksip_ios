import SwiftUI

/// The water reminders, a group of Notifications of their own: the nudges in the app, the
/// push reminders during a night, and how often they come. Getting Started's water step
/// lands here.
struct WaterRemindersSection: View {
    let numbers: NotificationNumbers
    let guideTarget: ProfileGuideTarget?
    @Environment(ProfileStore.self) private var profileStore
    @Environment(SettingsEnvironment.self) private var settings
    @Environment(\.openURL) private var openURL

    @State private var checkingPermission = false
    @State private var permissionDenied = false

    /// On while the permission question is up, so the switch doesn't jump back mid-ask.
    private var pushRemindersOn: Bool {
        checkingPermission || profileStore.userProfile.waterReminderIntervalMinutes != nil
    }

    var body: some View {
        SettingsSection(String(localized: "Water reminders")) {
            DSToggleRow(String(localized: "In the app"),
                              subtitle: String(localized: "Nudges to drink water between alcoholic drinks"),
                              icon: "drop.fill",
                              isOn: profileStore.binding(\.waterSuggestions))
            if guideTarget == .water {
                SettingsGuideHint(String(localized: "Turn on push reminders and choose the interval."))
            }
            DSToggleRow(String(localized: "Push reminders"),
                              subtitle: String(localized: "Notify you if you haven't logged water during a night"),
                              icon: "bell.badge.fill",
                              isOn: Binding(get: { pushRemindersOn }, set: { setPushReminders($0) }))
                .settingsGuideHighlight(guideTarget == .water && !pushRemindersOn)
                .disabled(checkingPermission)
            if guideTarget == .water && permissionDenied {
                permissionDeniedRow
            }
            if pushRemindersOn {
                intervalRow
                    .settingsGuideHighlight(guideTarget == .water)
            }
        }
    }

    /// On asks for notification permission first and saves only once it's granted.
    private func setPushReminders(_ on: Bool) {
        guard on else {
            profileStore.updateSetting { $0.waterReminderIntervalMinutes = nil }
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
                profileStore.updateSetting { $0.waterReminderIntervalMinutes = minutes }
            }
        }
    }

    private var permissionDeniedRow: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text("Allow Tracksip notifications in iPhone Settings, then try again.")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
            Button("Open iPhone Settings") { openURL(SettingsLinks.iPhoneSettings) }
                .buttonStyle(.dsPill)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var intervalRow: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            SettingsValueLabel(title: String(localized: "Remind me every"), value: "\(numbers.waterInterval) min")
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
