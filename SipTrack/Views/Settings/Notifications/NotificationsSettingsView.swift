import SwiftUI
import UIKit

// MARK: - Notifications

/// Friends' pushes, the warnings during a night, water reminders and the morning
/// check-in. Switches save as they flip; the numbers save a moment after the last
/// change, so holding a stepper doesn't send a save for every step.
struct NotificationsSettingsView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var firebase: FirebaseManager
    @Environment(\.openURL) private var openURL
    private let guideTarget: ProfileGuideTarget?

    /// `notification_prefs/{uid}`; on until loaded, and the switches stay disabled
    /// until then so a stale "on" is never written over a saved "off".
    @State private var notifyReactions = true
    @State private var notifyComments = true
    @State private var notifyReplies = true
    @State private var notifyFriendNights = true
    @State private var notifyAppNews = false
    @State private var notificationPrefsLoaded = false

    @State private var drinksPerHour = 2
    @State private var caloriesPerNight = 800
    @State private var waterReminderInterval = 25
    /// The numbers' save, waiting for the steppers and the slider to settle.
    @State private var pendingNumbersSave: Task<Void, Never>?
    /// The numbers moved since the last save. Only those are written, so this page's copy
    /// of the others (older, if they were changed on the other tab) is never written back.
    @State private var movedNumbers: Set<NotificationNumber> = []

    enum NotificationNumber: Hashable { case drinksPerHour, caloriesPerNight, waterInterval }

    @State private var checkingWaterPermission = false
    @State private var waterPermissionDenied = false

    init(guideTarget: ProfileGuideTarget? = nil) {
        self.guideTarget = guideTarget
    }

    var body: some View {
        ScrollViewReader { scroll in
            List {
                if firebase.isSignedIn {
                    friendsSection
                    appNewsSection
                }
                nightSection
                waterSection
                morningsSection
            }
            .settingsList()
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .task { await loadNotificationPrefs() }
            .task(id: guideTarget) {
                guard let guideTarget else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                scroll.scrollTo(guideTarget, anchor: .top)
            }
            .onAppear { loadNumbers() }
            .onDisappear { flushNumbers() }
            // A number saved elsewhere (this page on the other tab) shows here too.
            .onChange(of: appState.userProfile.notifications.drinksPerHour) { _, _ in reloadNumbers() }
            .onChange(of: appState.userProfile.notifications.caloriesPerNight) { _, _ in reloadNumbers() }
            .onChange(of: appState.userProfile.waterReminderIntervalMinutes) { _, _ in reloadNumbers() }
        }
    }

    // MARK: Friends

    private var friendsSection: some View {
        Section {
            SettingsSwitch(title: "A friend starts a night", isOn: prefBinding("friend_nights", $notifyFriendNights))
            SettingsSwitch(title: "Reactions", isOn: prefBinding("reactions", $notifyReactions))
            SettingsSwitch(title: "Comments", isOn: prefBinding("comments", $notifyComments))
            SettingsSwitch(title: "Replies & mentions", isOn: prefBinding("replies", $notifyReplies))
        } header: {
            Text("Friends")
        }
        .settingsRows()
        .disabled(!notificationPrefsLoaded)
    }

    private var appNewsSection: some View {
        Section {
            SettingsSwitch(title: "App news", isOn: prefBinding("app_news", $notifyAppNews))
        } footer: {
            Text("A notification when Tracksip has something new.")
        }
        .settingsRows()
        .disabled(!notificationPrefsLoaded)
    }

    /// Optimistic: flips at once, saves one key with merge, and flips back with a
    /// notice if the save fails (unless the user has flipped it again since).
    private func prefBinding(_ key: String, _ value: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { value.wrappedValue },
            set: { newValue in
                value.wrappedValue = newValue
                Task {
                    // App news is asked for on purpose, so ask iOS too.
                    if key == "app_news", newValue,
                       await WaterReminderManager.shared.requestPermissionIfNeeded() {
                        await PushRegistration.registerIfAuthorized()
                    }
                    do {
                        try await FirebaseManager.shared.setNotificationPref(key, on: newValue)
                    } catch {
                        if value.wrappedValue == newValue { value.wrappedValue = !newValue }
                        showSocialNotice(title: "Couldn't save", message: error.localizedDescription)
                    }
                }
            }
        )
    }

    private func loadNotificationPrefs() async {
        guard let prefs = try? await FirebaseManager.shared.notificationPrefs() else { return }
        notifyReactions = prefs.reactions
        notifyComments = prefs.comments
        notifyReplies = prefs.replies
        notifyFriendNights = prefs.friendNights
        notifyAppNews = prefs.appNews
        notificationPrefsLoaded = true
    }

    // MARK: During a night

    private var warningsOn: Bool { appState.userProfile.notifications.enabled }

    private var nightSection: some View {
        Section {
            if guideTarget == .calories {
                SettingsGuideHint(title: "Turn on safety warnings and set your nightly calorie limit.")
                    .id(ProfileGuideTarget.calories)
            }
            SettingsSwitch(title: "Safety warnings", isOn: appState.settingBinding(\.notifications.enabled))
                .guideHighlight(guideTarget == .calories && !warningsOn)
            if warningsOn {
                stepperRow("Drinks per hour", value: drinksPerHourBinding, range: 1...10)
                if appState.showsCalories {
                    stepperRow("Calories per night", value: caloriesPerNightBinding, range: 200...2000, step: 10)
                        .guideHighlight(guideTarget == .calories)
                }
                SettingsSwitch(title: "Nearing my limit", isOn: appState.settingBinding(\.notifications.bacApproachWarning))
                SettingsSwitch(title: "Stage changes", isOn: appState.settingBinding(\.notifications.stageChangeWarning))
            }
        } header: {
            Text("During a night")
        } footer: {
            Text("Shown in the app while a night is running.")
        }
        .settingsRows()
    }

    private func stepperRow(_ label: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int = 1) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack {
                Text(label)
                    .foregroundStyle(AppColors.text)
                Spacer(minLength: 8)
                Text("\(value.wrappedValue)")
                    .monospacedDigit()
                    .foregroundStyle(AppColors.textSecondary)
            }
        }
    }

    private var drinksPerHourBinding: Binding<Int> {
        Binding(
            get: { drinksPerHour },
            set: { drinksPerHour = $0; scheduleNumbersSave(.drinksPerHour) }
        )
    }

    private var caloriesPerNightBinding: Binding<Int> {
        Binding(
            get: { caloriesPerNight },
            set: { caloriesPerNight = $0; scheduleNumbersSave(.caloriesPerNight) }
        )
    }

    // MARK: Water

    /// On while the permission question is up, so the switch doesn't jump back mid-ask.
    private var pushRemindersOn: Bool {
        checkingWaterPermission || appState.userProfile.waterReminderIntervalMinutes != nil
    }

    private var waterSection: some View {
        Section {
            SettingsSwitch(
                title: "Water reminders",
                subtitle: "Nudges to drink water between alcoholic drinks",
                isOn: appState.settingBinding(\.waterSuggestions)
            )
            if guideTarget == .water {
                SettingsGuideHint(title: "Turn on push reminders and choose the interval.")
                    .id(ProfileGuideTarget.water)
            }
            SettingsSwitch(
                title: "Push reminders",
                subtitle: "Notify you if you haven't logged water during a night",
                isOn: pushRemindersBinding
            )
            .guideHighlight(guideTarget == .water && !pushRemindersOn)
            .disabled(checkingWaterPermission)
            if guideTarget == .water && waterPermissionDenied {
                permissionDeniedRow
            }
            if pushRemindersOn {
                intervalRow
                    .guideHighlight(guideTarget == .water)
            }
        } header: {
            Text("Water")
        }
        .settingsRows()
    }

    private var pushRemindersBinding: Binding<Bool> {
        Binding(
            get: { pushRemindersOn },
            set: { setPushReminders($0) }
        )
    }

    /// On asks for notification permission first and saves only once it's granted.
    private func setPushReminders(_ on: Bool) {
        guard on else {
            appState.updateSetting { $0.waterReminderIntervalMinutes = nil }
            return
        }
        checkingWaterPermission = true
        waterPermissionDenied = false
        Task {
            let granted = await WaterReminderManager.shared.requestPermissionIfNeeded()
            checkingWaterPermission = false
            waterPermissionDenied = !granted
            if granted {
                let minutes = waterReminderInterval
                appState.updateSetting { $0.waterReminderIntervalMinutes = minutes }
            }
        }
    }

    private var permissionDeniedRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Allow Tracksip notifications in iPhone Settings, then try again.")
                .font(.footnote)
                .foregroundStyle(AppColors.textSecondary)
            Button("Open iPhone Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.borderless)
            .tint(AppColors.accent)
        }
        .padding(.vertical, 4)
    }

    private var intervalRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Remind me every")
                    .foregroundStyle(AppColors.text)
                Spacer(minLength: 8)
                Text("\(waterReminderInterval) min")
                    .monospacedDigit()
                    .foregroundStyle(AppColors.textSecondary)
            }
            .accessibilityHidden(true)
            Slider(value: intervalBinding, in: 10...60, step: 1)
                .tint(SettingsStyle.switchTint)
                .accessibilityLabel("Remind me every")
                .accessibilityValue("\(waterReminderInterval) minutes")
            Text("During a night, logging water restarts this interval.")
                .font(.footnote)
                .foregroundStyle(AppColors.textSecondary)
        }
        .padding(.vertical, 6)
    }

    private var intervalBinding: Binding<Double> {
        Binding(
            get: { Double(waterReminderInterval) },
            set: { waterReminderInterval = Int($0); scheduleNumbersSave(.waterInterval) }
        )
    }

    // MARK: Mornings

    private var morningsSection: some View {
        Section {
            NavigationLink {
                AIFeaturesSettingsView()
                    .endsAboveAppTabBar()
            } label: {
                SettingsRowLabel(title: "Morning check-in", detail: "With AI features")
            }
        } header: {
            Text("Mornings")
        } footer: {
            Text("The morning check-in comes with AI features. Turn them on or off there.")
        }
        .settingsRows()
    }

    // MARK: Saving the numbers

    private func loadNumbers() {
        let p = appState.userProfile
        drinksPerHour = p.notifications.drinksPerHour
        caloriesPerNight = p.notifications.caloriesPerNight
        waterReminderInterval = min(p.waterReminderIntervalMinutes ?? 25, 60)
    }

    /// Shows a number saved elsewhere, unless this page has its own change waiting.
    /// Push reminders off leave the slider where it was, for turning them back on.
    private func reloadNumbers() {
        guard pendingNumbersSave == nil else { return }
        let p = appState.userProfile
        drinksPerHour = p.notifications.drinksPerHour
        caloriesPerNight = p.notifications.caloriesPerNight
        if let minutes = p.waterReminderIntervalMinutes {
            waterReminderInterval = min(minutes, 60)
        }
    }

    private func scheduleNumbersSave(_ moved: NotificationNumber) {
        movedNumbers.insert(moved)
        pendingNumbersSave?.cancel()
        pendingNumbersSave = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            saveNumbers()
        }
    }

    /// Leaving the page saves a change still waiting.
    private func flushNumbers() {
        guard let pending = pendingNumbersSave else { return }
        pending.cancel()
        saveNumbers()
    }

    private func saveNumbers() {
        pendingNumbersSave = nil
        let moved = movedNumbers
        movedNumbers = []
        let p = appState.userProfile
        let drinks = drinksPerHour
        let calories = caloriesPerNight
        let interval = waterReminderInterval
        let savesDrinks = moved.contains(.drinksPerHour) && p.notifications.drinksPerHour != drinks
        let savesCalories = moved.contains(.caloriesPerNight) && p.notifications.caloriesPerNight != calories
        // The interval is only kept while push reminders are on.
        let savesInterval = moved.contains(.waterInterval)
            && p.waterReminderIntervalMinutes != nil && p.waterReminderIntervalMinutes != interval
        guard savesDrinks || savesCalories || savesInterval else { return }
        appState.updateSetting { profile in
            if savesDrinks { profile.notifications.drinksPerHour = drinks }
            if savesCalories { profile.notifications.caloriesPerNight = calories }
            if savesInterval { profile.waterReminderIntervalMinutes = interval }
        }
    }
}
