import SwiftUI

// MARK: - Notifications

/// Friends' pushes, app news, the warnings during a night, water reminders and the morning
/// check-in. Switches save as they flip; the numbers save a moment after the last change
/// (`NotificationNumbers`).
struct NotificationsScreen: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var firebase: FirebaseManager
    @Environment(SettingsEnvironment.self) private var settings
    private let guideTarget: ProfileGuideTarget?

    /// `notification_prefs/{uid}`; on until loaded, and the switches stay disabled until
    /// then so a stale "on" is never written over a saved "off".
    @State private var prefs = NotificationPrefs()
    @State private var prefsLoaded = false
    @State private var numbers = NotificationNumbers()

    init(guideTarget: ProfileGuideTarget? = nil) {
        self.guideTarget = guideTarget
    }

    var body: some View {
        ScrollViewReader { scroll in
            SettingsScrollPage("Notifications") {
                if firebase.isSignedIn {
                    friendsSection
                    appNewsSection
                }
                nightSection
                WaterRemindersSection(numbers: numbers, guideTarget: guideTarget)
                    .id(ProfileGuideTarget.water)
                morningsSection
            }
            .task { await loadPrefs() }
            .task(id: guideTarget) {
                guard let guideTarget else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                scroll.scrollTo(guideTarget, anchor: .top)
            }
            .onAppear { numbers.load(from: appState) }
            .onDisappear { numbers.flush() }
            // A number saved elsewhere (this page on the other tab) shows here too.
            .onChange(of: appState.userProfile.notifications.drinksPerHour) { _, _ in numbers.reload() }
            .onChange(of: appState.userProfile.notifications.caloriesPerNight) { _, _ in numbers.reload() }
            .onChange(of: appState.userProfile.waterReminderIntervalMinutes) { _, _ in numbers.reload() }
        }
    }

    // MARK: Friends

    private var friendsSection: some View {
        SettingsSection("Friends") {
            SettingsToggleRow("A friend starts a night", isOn: prefBinding("friend_nights", \.friendNights))
            SettingsToggleRow("Reactions", isOn: prefBinding("reactions", \.reactions))
            SettingsToggleRow("Comments", isOn: prefBinding("comments", \.comments))
            SettingsToggleRow("Replies & mentions", isOn: prefBinding("replies", \.replies))
        }
        .disabled(!prefsLoaded)
    }

    private var appNewsSection: some View {
        SettingsSection {
            SettingsToggleRow("App news", isOn: prefBinding("app_news", \.appNews))
        } footer: {
            Text("A notification when Tracksip has something new.")
        }
        .disabled(!prefsLoaded)
    }

    /// Optimistic: flips at once, saves one key with merge, and flips back with a notice if
    /// the save fails (unless the user has flipped it again since).
    private func prefBinding(_ key: String, _ field: WritableKeyPath<NotificationPrefs, Bool>) -> Binding<Bool> {
        Binding(
            get: { prefs[keyPath: field] },
            set: { newValue in
                prefs[keyPath: field] = newValue
                Task {
                    // App news is asked for on purpose, so ask iOS too.
                    if key == "app_news", newValue {
                        _ = await settings.requestNotifications()
                    }
                    do {
                        try await firebase.setNotificationPref(key, on: newValue)
                    } catch {
                        if prefs[keyPath: field] == newValue { prefs[keyPath: field] = !newValue }
                        settings.showFailure("Couldn't save", message: error.localizedDescription)
                    }
                }
            }
        )
    }

    private func loadPrefs() async {
        guard let loaded = try? await firebase.notificationPrefs() else { return }
        prefs = loaded
        prefsLoaded = true
    }

    // MARK: During a night

    private var warningsOn: Bool { appState.userProfile.notifications.enabled }

    private var nightSection: some View {
        SettingsSection("During a night") {
            if guideTarget == .calories {
                SettingsGuideHint("Turn on safety warnings and set your nightly calorie limit.")
            }
            SettingsToggleRow("Safety warnings", isOn: appState.settingBinding(\.notifications.enabled))
                .settingsGuideHighlight(guideTarget == .calories && !warningsOn)
            if warningsOn {
                stepperRow("Drinks per hour", value: numbers.drinksPerHour, range: 1...10) {
                    numbers.set(.drinksPerHour, to: $0)
                }
                if appState.showsCalories {
                    stepperRow("Calories per night", value: numbers.caloriesPerNight, range: 200...2000, step: 10) {
                        numbers.set(.caloriesPerNight, to: $0)
                    }
                    .settingsGuideHighlight(guideTarget == .calories)
                }
                SettingsToggleRow("Nearing my limit", isOn: appState.settingBinding(\.notifications.bacApproachWarning))
                SettingsToggleRow("Stage changes", isOn: appState.settingBinding(\.notifications.stageChangeWarning))
            }
        } footer: {
            Text("Shown in the app while a night is running.")
        }
        // On the whole group: a group's rows lose their own ids.
        .id(ProfileGuideTarget.calories)
    }

    private func stepperRow(_ label: String, value: Int, range: ClosedRange<Int>, step: Int = 1,
                            set: @escaping (Int) -> Void) -> some View {
        Stepper(value: Binding(get: { value }, set: set), in: range, step: step) {
            HStack(spacing: DSSpacing.xs) {
                Text(label)
                    .dsText(.body, weight: .medium)
                    .foregroundStyle(DSColor.textPrimary)
                Spacer(minLength: DSSpacing.xs)
                Text("\(value)")
                    .dsText(.body)
                    .monospacedDigit()
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.xs)
        .frame(minHeight: DSSize.rowCompact)
    }

    // MARK: Mornings

    private var morningsSection: some View {
        SettingsSection("Mornings") {
            SettingsLinkRow("Morning check-in", value: "With Coach") {
                CoachScreen()
            }
        } footer: {
            Text("The morning check-in comes with Coach & reports. Turn it on or off there.")
        }
    }
}
