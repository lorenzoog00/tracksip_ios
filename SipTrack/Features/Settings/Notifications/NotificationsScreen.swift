import SwiftUI

// MARK: - Notifications

/// Friends' pushes, app news, the warnings during a night, water reminders and the morning
/// check-in. Switches save as they flip; the numbers save a moment after the last change
/// (`NotificationNumbers`).
struct NotificationsScreen: View {
    @Environment(ProfileStore.self) private var profileStore
    @EnvironmentObject private var firebase: FirebaseManager
    @Environment(SettingsEnvironment.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var guideTarget: ProfileGuideTarget? = nil

    /// `notification_prefs/{uid}`; on until loaded, and the switches stay disabled until
    /// then so a stale "on" is never written over a saved "off".
    @State private var prefs = NotificationPrefs()
    @State private var prefsLoaded = false
    @State private var numbers = NotificationNumbers()

    var body: some View {
        ScrollViewReader { scroll in
            SettingsScrollPage(String(localized: "Notifications")) {
                if firebase.isSignedIn {
                    friendsSection
                    appNewsSection
                }
                nightSection
                WaterRemindersSection(numbers: numbers, guideTarget: guideTarget)
                    .id(ProfileGuideTarget.water)
                yourNightsSection
            }
            .task { await loadPrefs() }
            .task(id: guideTarget) {
                guard let guideTarget else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                scroll.scrollTo(guideTarget, anchor: .top)
            }
            .onAppear { numbers.load(from: profileStore) }
            .onDisappear { numbers.flush() }
            // A number saved elsewhere (this page on the other tab) shows here too.
            .onChange(of: profileStore.userProfile.notifications.drinksPerHour) { _, _ in numbers.reload() }
            .onChange(of: profileStore.userProfile.notifications.caloriesPerNight) { _, _ in numbers.reload() }
            .onChange(of: profileStore.userProfile.waterReminderIntervalMinutes) { _, _ in numbers.reload() }
        }
    }

    // MARK: Friends

    private var friendsSection: some View {
        SettingsSection(String(localized: "Friends")) {
            DSToggleRow(String(localized: "A friend starts a night"), isOn: prefBinding("friend_nights", \.friendNights))
            DSToggleRow(String(localized: "Reactions"), isOn: prefBinding("reactions", \.reactions))
            DSToggleRow(String(localized: "Comments"), isOn: prefBinding("comments", \.comments))
            DSToggleRow(String(localized: "Replies & mentions"), isOn: prefBinding("replies", \.replies))
        }
        .disabled(!prefsLoaded)
    }

    private var appNewsSection: some View {
        SettingsSection {
            DSToggleRow(String(localized: "App news"), isOn: prefBinding("app_news", \.appNews))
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
                        settings.showFailure(String(localized: "Couldn't save"), message: error.localizedDescription)
                    }
                }
            }
        )
    }

    private func loadPrefs() async {
        guard let loaded = try? await firebase.notificationPrefs() else { return }
        withAnimation(DSMotion.fade) {
            prefs = loaded
            prefsLoaded = true
        }
    }

    // MARK: During a night

    private var warningsOn: Bool { profileStore.userProfile.notifications.enabled }

    private var nightSection: some View {
        SettingsSection(String(localized: "During a night")) {
            if guideTarget == .calories {
                SettingsGuideHint(title: String(localized: "Turn on safety warnings and set your nightly calorie limit."))
            }
            // The write is what animates, so the groups under this one slide with its rows.
            DSToggleRow(String(localized: "Safety warnings"), isOn: profileStore.binding(\.notifications.enabled)
                .animation(reduceMotion ? nil : DSMotion.travel))
                .settingsGuideHighlight(guideTarget == .calories && !warningsOn)
            if warningsOn {
                stepperRow(String(localized: "Drinks per hour"), value: numbers.drinksPerHour, range: 1...10) {
                    numbers.set(.drinksPerHour, to: $0)
                }
                if profileStore.showsCalories {
                    stepperRow(String(localized: "Calories per night"), value: numbers.caloriesPerNight, range: 200...2000, step: 10) {
                        numbers.set(.caloriesPerNight, to: $0)
                    }
                    .settingsGuideHighlight(guideTarget == .calories)
                }
                DSToggleRow(String(localized: "Nearing my limit"), isOn: profileStore.binding(\.notifications.bacApproachWarning))
                DSToggleRow(String(localized: "Stage changes"), isOn: profileStore.binding(\.notifications.stageChangeWarning))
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
            SettingsValueLabel(title: label, value: "\(value)")
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.xs)
        .frame(minHeight: DSSize.rowCompact)
    }

    // MARK: Your nights

    private var yourNightsSection: some View {
        SettingsSection(String(localized: "Your nights")) {
            DSToggleRow(String(localized: "Memories"), isOn: profileStore.binding(\.notifications.bringsMemories))
            SettingsLinkRow(String(localized: "Morning check-in"), value: String(localized: "With Coach")) {
                CoachScreen()
            }
        } footer: {
            Text("Memories bring back a night with photos: a month, 100 days or a year later. The morning check-in comes with Coach & reports. Turn it on or off there.")
        }
    }
}
