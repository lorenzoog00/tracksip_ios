import SwiftUI
import UIKit
import GoogleSignIn
import FirebaseAuth
import AuthenticationServices

struct ProfileView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var firebase: FirebaseManager
    @ObservedObject private var consent = ConsentManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private let guideTarget: ProfileGuideTarget?

    @State private var sex: Sex
    @State private var weightStr: String
    @State private var heightStr: String
    @State private var birthYearStr: String
    @State private var bacLimit: Double
    @State private var countryCode: String?
    @State private var driverType: DriverType
    @State private var waterSuggestions: Bool
    @State private var hapticsEnabled: Bool
    @State private var waterReminderEnabled: Bool
    @State private var waterReminderInterval: Int
    @State private var checkingWaterPermission = false
    @State private var waterPermissionDenied = false
    @State private var notificationsEnabled: Bool
    @State private var drinksPerHour: Int
    @State private var caloriesPerNight: Int
    @State private var bacApproachWarning: Bool
    @State private var stageChangeWarning: Bool

    @State private var saveState: SaveState = .idle
    @State private var showDiscardAlert = false
    @State private var showDeleteAccountConfirm = false
    @State private var deletingAccount = false
    /// Sign Out is disabled while the push token is being removed (at most ~2 s).
    @State private var isSigningOut = false
    @State private var deleteError: String? = nil
    @State private var showDeletePasswordPrompt = false
    @State private var versionCopied = false

    enum SaveState { case idle, saving, saved }

    init(guideTarget: ProfileGuideTarget? = nil) {
        self.guideTarget = guideTarget
        let p = DataStore.shared.loadUserProfile()
        _sex                  = State(initialValue: p.sex)
        _weightStr            = State(initialValue: "\(Int(p.weightKg))")
        _heightStr            = State(initialValue: p.heightCm.map { "\(Int($0))" } ?? "")
        _birthYearStr         = State(initialValue: p.birthYear.map { "\($0)" } ?? "")
        _bacLimit             = State(initialValue: p.bacLimit)
        _countryCode          = State(initialValue: p.countryCode)
        _driverType           = State(initialValue: p.driverType)
        _waterSuggestions     = State(initialValue: p.waterSuggestions)
        _hapticsEnabled       = State(initialValue: p.hapticsEnabled)
        _waterReminderEnabled  = State(initialValue: p.waterReminderIntervalMinutes != nil)
        _waterReminderInterval = State(initialValue: min(p.waterReminderIntervalMinutes ?? 25, 60))
        _notificationsEnabled = State(initialValue: p.notifications.enabled)
        _drinksPerHour        = State(initialValue: p.notifications.drinksPerHour)
        _caloriesPerNight     = State(initialValue: p.notifications.caloriesPerNight)
        _bacApproachWarning   = State(initialValue: p.notifications.bacApproachWarning)
        _stageChangeWarning   = State(initialValue: p.notifications.stageChangeWarning)
    }

    // MARK: - Dirty detection

    private var hasChanges: Bool {
        let p = appState.userProfile
        return sex != p.sex
            || (Double(weightStr) ?? p.weightKg) != p.weightKg
            || Double(heightStr) != p.heightCm
            || Int(birthYearStr) != p.birthYear
            || bacLimit != p.bacLimit
            || countryCode != p.countryCode
            || driverType != p.driverType
            || waterSuggestions != p.waterSuggestions
            || hapticsEnabled != p.hapticsEnabled
            || waterReminderEnabled != (p.waterReminderIntervalMinutes != nil)
            || (waterReminderEnabled && waterReminderInterval != (p.waterReminderIntervalMinutes ?? 25))
            || notificationsEnabled != p.notifications.enabled
            || drinksPerHour != p.notifications.drinksPerHour
            || caloriesPerNight != p.notifications.caloriesPerNight
            || bacApproachWarning != p.notifications.bacApproachWarning
            || stageChangeWarning != p.notifications.stageChangeWarning
    }

    var body: some View {
        ScrollViewReader { scroll in
            profileContent(scroll: scroll)
        }
    }

    private func profileContent(scroll: ScrollViewProxy) -> some View {
        ZStack(alignment: .bottom) {
            AppColors.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 6) {

                    // MARK: Avatar header

                    avatarHeader
                        .padding(.bottom, 12)

                    // MARK: Subscription banner
                    NavigationLink(value: Route.subscription) {
                        HStack(spacing: 12) {
                            ZStack {
                                Circle()
                                    .fill(AppColors.accentDim)
                                    .frame(width: 36, height: 36)
                                Image(systemName: appState.isPro ? "crown.fill" : "crown")
                                    .font(.system(size: 17))
                                    .foregroundStyle(AppColors.accent)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(appState.isPro ? "Tracksip Pro" : "Upgrade to Pro")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(AppColors.accent)
                                Text(appState.isPro ? "All features unlocked" : "Unlock all features")
                                    .font(.system(size: 15))
                                    .foregroundStyle(AppColors.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(AppColors.textTertiary)
                        }
                        .padding(14)
                        .background(
                            LinearGradient(
                                colors: [AppColors.accentDim, AppColors.accentDim.opacity(0.5)],
                                startPoint: .leading, endPoint: .trailing
                            )
                        )
                        .cornerRadius(14)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(AppColors.accent.opacity(0.3), lineWidth: 1))
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 8)

                    // MARK: Body Metrics
                    ProfileSection(title: "Body Metrics", icon: "person.fill") {
                        pickerRow(label: "Biological Sex") {
                            Picker("Sex", selection: $sex) {
                                ForEach(Sex.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)
                        }
                        ProfileDivider()
                        numRow(label: "Weight", unit: "kg", text: $weightStr, placeholder: "70")
                        ProfileDivider()
                        numRow(label: "Height", unit: "cm", text: $heightStr, placeholder: "175", optional: true)
                        ProfileDivider()
                        numRow(label: "Birth Year", unit: nil, text: $birthYearStr, placeholder: "1995", optional: true)
                    }

                    // MARK: Country & Driving
                    ProfileSection(title: "Country & Driving", icon: "car.fill") {
                        VStack(alignment: .leading, spacing: 14) {

                            // Country picker
                            HStack {
                                Text("Country")
                                    .font(.system(size: 17))
                                    .foregroundStyle(AppColors.text)
                                Spacer()
                                Menu {
                                    Button {
                                        countryCode = nil
                                    } label: {
                                        Label("Not set", systemImage: "globe")
                                    }
                                    Divider()
                                    ForEach(LegalBACLimits.all) { c in
                                        Button {
                                            countryCode = c.countryCode
                                        } label: {
                                            HStack {
                                                Text("\(c.flagEmoji)  \(c.name)")
                                                Spacer()
                                                Text(String(format: "%.2f%%", c.general))
                                            }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        if let c = LegalBACLimits.find(countryCode) {
                                            Text(c.flagEmoji)
                                            Text(c.name)
                                                .font(.system(size: 17, weight: .medium))
                                                .foregroundStyle(AppColors.text)
                                        } else {
                                            Image(systemName: "globe")
                                                .foregroundStyle(AppColors.textTertiary)
                                            Text("Not set")
                                                .font(.system(size: 17))
                                                .foregroundStyle(AppColors.textTertiary)
                                        }
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 13))
                                            .foregroundStyle(AppColors.textTertiary)
                                    }
                                }
                            }

                            ProfileDivider()

                            // Driver tier
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Driver type")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(AppColors.textSecondary)
                                HStack(spacing: 8) {
                                    ForEach(DriverType.allCases, id: \.self) { d in
                                        Button {
                                            driverType = d
                                        } label: {
                                            VStack(spacing: 4) {
                                                Image(systemName: d.icon)
                                                    .font(.system(size: 17, weight: .semibold))
                                                Text(d.displayName)
                                                    .font(.system(size: 14, weight: .semibold))
                                                    .lineLimit(1)
                                                    .minimumScaleFactor(0.8)
                                            }
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .background(driverType == d ? AppColors.accent.opacity(0.15) : AppColors.surface)
                                            .foregroundStyle(driverType == d ? AppColors.accent : AppColors.textSecondary)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10)
                                                    .stroke(driverType == d ? AppColors.accent : AppColors.border, lineWidth: 1)
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                Text(driverType.sub)
                                    .font(.system(size: 14))
                                    .foregroundStyle(AppColors.textTertiary)
                            }

                            // Resolved limit summary
                            if let c = LegalBACLimits.find(countryCode) {
                                let resolved = c.limit(for: driverType)
                                HStack(spacing: 10) {
                                    Image(systemName: resolved == 0 ? "nosign" : "checkmark.shield.fill")
                                        .foregroundStyle(resolved == 0 ? AppColors.danger : AppColors.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Your drink-drive limit")
                                            .font(.system(size: 14))
                                            .foregroundStyle(AppColors.textTertiary)
                                        Text(resolved == 0 ? "Zero tolerance" : String(format: "%.2f%% BAC", resolved))
                                            .font(.system(size: 17, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(resolved == 0 ? AppColors.danger : AppColors.text)
                                    }
                                    Spacer()
                                }
                                .padding(10)
                                .background((resolved == 0 ? AppColors.danger : AppColors.accent).opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 10))

                                if let note = c.note {
                                    Text(note)
                                        .font(.system(size: 14))
                                        .foregroundStyle(AppColors.textTertiary)
                                }
                            } else {
                                Picker("BAC Limit (manual)", selection: $bacLimit) {
                                    Text("0.00%").tag(0.00)
                                    Text("0.02%").tag(0.02)
                                    Text("0.03%").tag(0.03)
                                    Text("0.05%").tag(0.05)
                                    Text("0.08%").tag(0.08)
                                }
                                .pickerStyle(.segmented)
                                Text("Pick a country above to auto-apply the local limit.")
                                    .font(.system(size: 14))
                                    .foregroundStyle(AppColors.textTertiary)
                            }
                        }
                    }

                    // MARK: Hydration
                    ProfileSection(title: "Hydration", icon: "drop.fill") {
                        Toggle(isOn: $waterSuggestions) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Water reminders")
                                    .font(.system(size: 17))
                                    .foregroundStyle(AppColors.text)
                                Text("Nudges to drink water between alcoholic drinks")
                                    .font(.system(size: 15))
                                    .foregroundStyle(AppColors.textSecondary)
                            }
                        }
                        .tint(AppColors.accent)

                        ProfileDivider()

                        guideHint(.water, "Turn on push reminders, choose the interval, and tap Save Changes.")

                        Toggle(isOn: $waterReminderEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Push water reminders")
                                    .font(.system(size: 17))
                                    .foregroundStyle(AppColors.text)
                                Text("Notify you if you haven't logged water during a night")
                                    .font(.system(size: 15))
                                    .foregroundStyle(AppColors.textSecondary)
                            }
                        }
                        .tint(AppColors.accent)
                        .guideHighlight(guideTarget == .water && !waterReminderEnabled)
                        .disabled(checkingWaterPermission)
                        .onChange(of: waterReminderEnabled) { enabled in
                            if enabled {
                                checkingWaterPermission = true
                                waterPermissionDenied = false
                                Task {
                                    let granted = await WaterReminderManager.shared.requestPermissionIfNeeded()
                                    checkingWaterPermission = false
                                    waterPermissionDenied = !granted
                                    if !granted { waterReminderEnabled = false }
                                }
                            }
                        }

                        if guideTarget == .water && waterPermissionDenied {
                            Text("Allow Tracksip notifications in iPhone Settings, then try again.")
                                .font(.footnote)
                                .foregroundStyle(AppColors.textSecondary)
                            Button("Open iPhone Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                            }
                            .tint(AppColors.accent)
                        }

                        if waterReminderEnabled {
                            ProfileDivider()
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Remind every")
                                        .font(.system(size: 17))
                                        .foregroundStyle(AppColors.text)
                                    Spacer()
                                    Text("\(waterReminderInterval) min")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(AppColors.accent)
                                }
                                Slider(value: Binding(
                                    get: { Double(waterReminderInterval) },
                                    set: { waterReminderInterval = Int($0) }
                                ), in: 10...60, step: 1)
                                .tint(AppColors.accent)
                                Text("During a night, logging water restarts this interval.")
                                    .font(.footnote)
                                    .foregroundStyle(AppColors.textSecondary)
                            }
                            .guideHighlight(guideTarget == .water)
                        }
                    }

                    // MARK: Feedback
                    ProfileSection(title: "Feedback", icon: "hand.tap.fill") {
                        Toggle(isOn: $hapticsEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Haptics")
                                    .font(.system(size: 17))
                                    .foregroundStyle(AppColors.text)
                                Text("Vibration feedback as you log drinks and track your night")
                                    .font(.system(size: 15))
                                    .foregroundStyle(AppColors.textSecondary)
                            }
                        }
                        .tint(AppColors.accent)
                    }

                    // MARK: Warnings
                    ProfileSection(title: "Warnings", icon: "bell.fill") {
                        guideHint(.calories, "Turn on in-app warnings, set your nightly calorie limit, and tap Save Changes.")
                        Toggle(isOn: $notificationsEnabled) {
                            Text("Enable in-app warnings")
                                .font(.system(size: 17))
                                .foregroundStyle(AppColors.text)
                        }
                        .tint(AppColors.accent)
                        .guideHighlight(guideTarget == .calories && !notificationsEnabled)

                        if notificationsEnabled {
                            ProfileDivider()
                            stepperRow(label: "Drinks per hour limit", value: $drinksPerHour, range: 1...10)
                            ProfileDivider()
                            stepperRow(label: "Calories per night limit", value: $caloriesPerNight, range: 200...2000, step: 10)
                                .guideHighlight(guideTarget == .calories)
                            ProfileDivider()
                            Toggle(isOn: $bacApproachWarning) {
                                Text("BAC approach warning")
                                    .font(.system(size: 17))
                                    .foregroundStyle(AppColors.text)
                            }
                            .tint(AppColors.accent)
                            ProfileDivider()
                            Toggle(isOn: $stageChangeWarning) {
                                Text("Stage change warning")
                                    .font(.system(size: 17))
                                    .foregroundStyle(AppColors.text)
                            }
                            .tint(AppColors.accent)
                        }
                    }

                    // MARK: Lock Screen
                    if #available(iOS 16.2, *) {
                        ProfileSection(title: "Lock Screen", icon: "lock.fill") {
                            NavigationLink {
                                LockScreenPickerView()
                                    .environmentObject(appState)
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Lock Screen Drinks")
                                            .font(.system(size: 17))
                                            .foregroundStyle(AppColors.text)
                                        let names = appState.userProfile.liveActivityDrinkIds.compactMap { id in
                                            appState.allDrinkTypes.first { $0.id == id }?.name
                                        }
                                        Text(names.isEmpty ? "None selected" : names.joined(separator: ", "))
                                            .font(.system(size: 15))
                                            .foregroundStyle(AppColors.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(AppColors.textTertiary)
                                }
                            }
                        }
                    }

                    // MARK: Account
                    ProfileSection(title: "Account", icon: "person.circle.fill") {
                        if firebase.isSignedIn {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle().fill(AppColors.accentDim).frame(width: 36, height: 36)
                                    Image(systemName: "icloud.fill")
                                        .font(.system(size: 17))
                                        .foregroundStyle(AppColors.accent)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Cloud sync active")
                                        .font(.system(size: 17, weight: .medium))
                                        .foregroundStyle(AppColors.text)
                                    if let email = firebase.userEmail {
                                        Text(email)
                                            .font(.system(size: 15))
                                            .foregroundStyle(AppColors.textSecondary)
                                    }
                                }
                                Spacer()
                                Button {
                                    guard !isSigningOut else { return }
                                    isSigningOut = true
                                    Task {
                                        await firebase.signOut()
                                        isSigningOut = false
                                    }
                                } label: {
                                    Text(isSigningOut ? "Signing Out..." : "Sign Out")
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundStyle(AppColors.danger)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(AppColors.dangerDim)
                                        .cornerRadius(8)
                                }
                                .disabled(isSigningOut)
                            }

                            ProfileDivider()

                            Button(role: .destructive) {
                                showDeleteAccountConfirm = true
                            } label: {
                                HStack(spacing: 10) {
                                    if deletingAccount {
                                        ProgressView().scaleEffect(0.8)
                                    } else {
                                        Image(systemName: "trash.fill")
                                            .font(.system(size: 16))
                                    }
                                    Text(deletingAccount ? "Deleting…" : "Delete Account")
                                        .font(.system(size: 17))
                                    Spacer()
                                }
                                .foregroundStyle(AppColors.danger)
                            }
                            .disabled(deletingAccount)

                            if let err = deleteError {
                                Text(err)
                                    .font(.system(size: 15))
                                    .foregroundStyle(AppColors.danger)
                            }

                            Text("Permanently removes your account and all cloud data.")
                                .font(.system(size: 14))
                                .foregroundStyle(AppColors.textTertiary)
                        } else {
                            NavigationLink(value: Route.auth(signUp: false)) {
                                HStack(spacing: 12) {
                                    ZStack {
                                        Circle().fill(AppColors.surface).frame(width: 36, height: 36)
                                        Image(systemName: "icloud.slash.fill")
                                            .font(.system(size: 17))
                                            .foregroundStyle(AppColors.textSecondary)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Sign in to sync")
                                            .font(.system(size: 17, weight: .medium))
                                            .foregroundStyle(AppColors.text)
                                        Text("Back up your data across devices")
                                            .font(.system(size: 15))
                                            .foregroundStyle(AppColors.textSecondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 15))
                                        .foregroundStyle(AppColors.textTertiary)
                                }
                            }
                        }
                    }

                    // MARK: Learn
                    ProfileSection(title: "AI Reports", icon: "sparkles") {
                        guideHint(.analysis, "Read what data is shared, then turn on AI reports if you want them.")
                        Toggle("Enable AI reports", isOn: Binding(
                            get: { appState.userProfile.aiReportsEnabled == true },
                            set: { appState.setAIReportsEnabled($0) }
                        ))
                        .padding()
                        .guideHighlight(guideTarget == .analysis)
                        Text("When enabled, your drink logs, BAC estimates, body measurements, night details and how you feel the morning after are sent to Anthropic to create reports. Reports may be generated automatically. You can turn this off at any time. AI reports can be wrong and do not provide medical advice.")
                            .font(.footnote)
                            .foregroundStyle(AppColors.textSecondary)
                            .padding(.horizontal)
                            .padding(.bottom)
                        Link("Anthropic Privacy Policy", destination: URL(string: "https://www.anthropic.com/legal/privacy")!)
                            .font(.footnote)
                            .padding(.bottom)
                    }

                    if appState.currentUserId != nil {
                        ProfileSection(title: "Help", icon: "questionmark.circle") {
                            NavigationLink(value: Route.gettingStarted) {
                                legalRow(label: "Getting Started")
                            }
                        }
                    }

                    ProfileSection(title: "About Alcohol & BAC", icon: "book.closed.fill") {
                        learnRow
                    }

                    adminSection

                    // MARK: Legal
                    ProfileSection(title: "Legal", icon: "doc.text.fill") {
                        if consent.requiresPrivacyOptions {
                            Button {
                                Task { await consent.presentPrivacyOptions() }
                            } label: {
                                legalRow(label: "Ad Privacy Choices")
                            }
                            if let error = consent.privacyError {
                                Text(error).font(.footnote).foregroundStyle(AppColors.danger)
                            }
                            ProfileDivider()
                        }
                        Link(destination: URL(string: "https://tracksip.online/policy")!) {
                            legalRow(label: "Privacy Policy")
                        }
                        ProfileDivider()
                        Link(destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!) {
                            legalRow(label: "Terms of Use")
                        }
                    }

                    versionFooter

                    Color.clear.frame(height: hasChanges ? 100 : 32)
                }
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.immediately)
            .task(id: guideTarget) {
                guard let guideTarget else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                scroll.scrollTo(guideTarget, anchor: .top)
            }

            // MARK: Sticky save bar
            if hasChanges {
                saveBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: hasChanges)
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(hasChanges)
        .toolbar {
            if hasChanges {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showDiscardAlert = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .medium))
                            Text("Back")
                        }
                        .foregroundStyle(AppColors.textSecondary)
                    }
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil, from: nil, for: nil
                    )
                }
                .foregroundStyle(AppColors.accent)
            }
        }
        .onAppear { loadFromProfile(appState.userProfile) }
        .onChange(of: showDiscardAlert) { _, asked in
            guard asked else { return }
            showDiscardAlert = false
            NoticeCenter.shared.show(Notice(
                icon: "arrow.uturn.backward",
                tone: .danger,
                title: "Discard changes?",
                message: "Your unsaved changes will be lost.",
                actions: [
                    NoticeAction("Discard", kind: .destructive) { dismiss() },
                    NoticeAction("Keep editing", kind: .quiet)
                ]
            ))
        }
        .onChange(of: showDeleteAccountConfirm) { _, asked in
            guard asked else { return }
            showDeleteAccountConfirm = false
            NoticeCenter.shared.show(Notice(
                icon: "person.crop.circle.badge.xmark",
                tone: .danger,
                title: "Delete account?",
                message: "This is permanent. Your cloud account, events, drinks, and profile will be erased.",
                actions: [
                    // The notice is gone before this runs, so the Google
                    // re-authentication sheet has a clear screen to open onto.
                    NoticeAction("Delete forever", kind: .destructive) {
                        Task { await performDeleteAccount() }
                    },
                    NoticeAction("Cancel", kind: .quiet)
                ]
            ))
        }
        .onChange(of: showDeletePasswordPrompt) { _, asked in
            guard asked else { return }
            showDeletePasswordPrompt = false
            NoticeCenter.shared.show(Notice(
                icon: "lock.fill",
                tone: .danger,
                title: "Confirm your password",
                message: "For your security, enter your password to delete your account.",
                field: NoticeField(placeholder: "Password"),
                actions: [
                    NoticeAction("Delete forever", kind: .destructive, input: { password in
                        Task { await performDeleteAccount(password: password) }
                    }),
                    NoticeAction("Cancel", kind: .quiet)
                ]
            ))
        }
    }

    // MARK: - Sub-views

    /// Which build this actually is.
    ///
    /// Without it there is no way to tell a TestFlight build from the App Store
    /// one from inside the app, and a fix that is sitting in TestFlight looks
    /// exactly like a fix that does not work. Tap to copy, so a bug report can
    /// say which build it came from.
    private var versionFooter: some View {
        Button {
            UIPasteboard.general.string = AppVersion.current
            withAnimation(.easeOut(duration: 0.15)) { versionCopied = true }
            Task {
                try? await Task.sleep(for: .seconds(2))
                withAnimation(.easeOut(duration: 0.2)) { versionCopied = false }
            }
        } label: {
            Text(versionCopied ? "Copied" : AppVersion.current)
                .font(.system(size: 15))
                .foregroundStyle(versionCopied ? AppColors.accent : AppColors.textTertiary)
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("App version \(AppVersion.current). Double tap to copy.")
    }

    /// Hidden admin tools, shown only to `AdminAccess.uids`. The server checks
    /// its own admin list on every call, so this only hides the row.
    @ViewBuilder
    private var adminSection: some View {
        if AdminAccess.canReviewPhotos(uid: appState.currentUserId) {
            ProfileSection(title: "Admin", icon: "checkmark.seal.fill") {
                NavigationLink {
                    PhotoReviewView()
                } label: {
                    HStack(spacing: 12) {
                        Text("Review photos")
                            .font(.system(size: 17))
                            .foregroundStyle(AppColors.text)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(AppColors.textTertiary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var learnRow: some View {
        NavigationLink(destination: LearnView()) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Alcohol & BAC Guide")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(AppColors.text)
                    Text("What BAC is, how it's calculated, safe limits")
                        .font(.system(size: 15))
                        .foregroundStyle(AppColors.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(AppColors.textTertiary)
            }
        }
        .buttonStyle(.plain)
    }

    private var avatarHeader: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(AppColors.accentDim)
                    .frame(width: 72, height: 72)
                Image(systemName: "person.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(AppColors.accent)
            }
            if let email = firebase.userEmail {
                Text(email)
                    .font(.system(size: 16))
                    .foregroundStyle(AppColors.textSecondary)
            }
        }
        .padding(.top, 8)
    }

    private var saveBar: some View {
        VStack(spacing: 0) {
            Divider().background(AppColors.border)
            HStack(spacing: 12) {
                Button {
                    withAnimation { loadFromProfile(appState.userProfile) }
                } label: {
                    Text("Discard")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(AppColors.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(AppColors.surface)
                        .cornerRadius(14)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(AppColors.border, lineWidth: 1))
                }

                Button { saveProfile() } label: {
                    Group {
                        switch saveState {
                        case .saving:
                            ProgressView().tint(.black)
                        case .saved:
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark")
                                Text("Saved!")
                            }
                            .font(.system(size: 17, weight: .bold))
                        case .idle:
                            Text("Save Changes")
                                .font(.system(size: 17, weight: .bold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(
                        LinearGradient(
                            colors: [AppColors.accentWarm, AppColors.accent],
                            startPoint: .leading, endPoint: .trailing
                        )
                    )
                    .foregroundStyle(.black)
                    .cornerRadius(14)
                    .shadow(color: AppColors.accentGlow, radius: 10, y: 3)
                }
                .disabled(saveState == .saving || checkingWaterPermission)
                .guideHighlight(guideTarget == .water || guideTarget == .calories, radius: 14)
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
            .background(AppColors.background)
        }
    }

    @ViewBuilder
    private func guideHint(_ target: ProfileGuideTarget, _ title: LocalizedStringKey) -> some View {
        if guideTarget == target {
            Label(title, systemImage: "arrow.down")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppColors.accentWarm)
                .id(target)
        }
    }

    @ViewBuilder
    private func legalRow(label: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 17))
                .foregroundStyle(AppColors.text)
            Spacer()
            Image(systemName: "arrow.up.right")
                .font(.system(size: 15))
                .foregroundStyle(AppColors.textTertiary)
        }
    }

    // MARK: - Field helpers

    @ViewBuilder
    private func pickerRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(AppColors.textSecondary)
                .textCase(.uppercase)
                .kerning(0.5)
            content()
        }
    }

    @ViewBuilder
    private func numRow(label: String, unit: String?, text: Binding<String>, placeholder: String, optional: Bool = false) -> some View {
        HStack {
            Text(label + (optional ? " (optional)" : ""))
                .font(.system(size: 17))
                .foregroundStyle(optional ? AppColors.textSecondary : AppColors.text)
            Spacer()
            HStack(spacing: 4) {
                TextField(placeholder, text: text)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(AppColors.text)
                    .frame(width: 60)
                if let unit {
                    Text(unit)
                        .font(.system(size: 16))
                        .foregroundStyle(AppColors.textTertiary)
                }
            }
        }
    }

    @ViewBuilder
    private func stepperRow(label: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int = 1) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 17))
                .foregroundStyle(AppColors.text)
            Spacer()
            Stepper("\(value.wrappedValue)", value: value, in: range, step: step)
                .foregroundStyle(AppColors.text)
        }
    }

    // MARK: - Logic

    private func loadFromProfile(_ p: UserProfile) {
        sex                  = p.sex
        weightStr            = "\(Int(p.weightKg))"
        heightStr            = p.heightCm.map { "\(Int($0))" } ?? ""
        birthYearStr         = p.birthYear.map { "\($0)" } ?? ""
        bacLimit             = p.bacLimit
        countryCode          = p.countryCode
        driverType           = p.driverType
        waterSuggestions      = p.waterSuggestions
        hapticsEnabled        = p.hapticsEnabled
        waterReminderEnabled  = p.waterReminderIntervalMinutes != nil
        waterReminderInterval = min(p.waterReminderIntervalMinutes ?? 25, 60)
        notificationsEnabled  = p.notifications.enabled
        drinksPerHour        = p.notifications.drinksPerHour
        caloriesPerNight     = p.notifications.caloriesPerNight
        bacApproachWarning   = p.notifications.bacApproachWarning
        stageChangeWarning   = p.notifications.stageChangeWarning
    }

    private func saveProfile() {
        saveState = .saving
        var profile = appState.userProfile
        profile.sex              = sex
        if let w = Double(weightStr), w >= 30, w <= 300 { profile.weightKg = w }
        if let h = Double(heightStr), h >= 100, h <= 250 { profile.heightCm = h } else if heightStr.isEmpty { profile.heightCm = nil }
        let currentYear = Calendar.current.component(.year, from: Date())
        if let y = Int(birthYearStr), y > 1900, y < currentYear { profile.birthYear = y } else if birthYearStr.isEmpty { profile.birthYear = nil }
        profile.bacLimit         = bacLimit
        profile.countryCode      = countryCode
        profile.driverType       = driverType
        // If country is set, keep bacLimit in sync with the resolved value
        // so legacy code paths reading profile.bacLimit directly stay correct.
        if let c = LegalBACLimits.find(countryCode) {
            profile.bacLimit = c.limit(for: driverType)
        }
        profile.waterSuggestions = waterSuggestions
        profile.hapticsEnabled   = hapticsEnabled
        profile.waterReminderIntervalMinutes = waterReminderEnabled ? waterReminderInterval : nil
        profile.notifications = NotificationPreferences(
            enabled: notificationsEnabled,
            drinksPerHour: drinksPerHour,
            caloriesPerNight: caloriesPerNight,
            bacApproachWarning: bacApproachWarning,
            stageChangeWarning: stageChangeWarning
        )
        appState.updateUserProfile(profile)
        withAnimation { saveState = .saved }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation { saveState = .idle }
        }
    }

    private func performDeleteAccount(password: String? = nil) async {
        deletingAccount = true
        deleteError = nil
        defer { deletingAccount = false }
        switch await firebase.deleteAccount(password: password) {
        case .deleted:
            appState.shouldShowAuth = true
        case .cancelled:
            break
        case .needsPassword:
            // Email/password accounts have to prove it's them before the
            // backend will accept the delete. The notice owns the field now,
            // and a fresh one starts empty.
            showDeletePasswordPrompt = true
        case .failed(let message):
            deleteError = message
        }
    }
}

// MARK: - Body & limits

/// Sex, weight, height and birth year, then the country, driver type and the limit
/// they give. Pickers save at once; the number fields save when they're left, through
/// the limits the old Save Changes applied.
struct BodyLimitsSettingsView: View {
    @EnvironmentObject var appState: AppState

    enum Field: Hashable { case weight, height, birthYear }

    @FocusState private var focused: Field?
    @State private var weightStr = ""
    @State private var heightStr = ""
    @State private var birthYearStr = ""
    /// Why the last number typed wasn't saved.
    @State private var fieldError: String?

    var body: some View {
        List {
            bodySection
            DrivingLimitSettingsSection()
        }
        .settingsList()
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Body & limits")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = nil }
                    .foregroundStyle(AppColors.accent)
            }
        }
        .onAppear { loadFields() }
        // Leaving a field (Done, another field, a scroll) saves it.
        .onChange(of: focused) { left, _ in
            if let left { commit(left) }
        }
        .onDisappear {
            if let field = focused { commit(field) }
        }
    }

    private var bodySection: some View {
        Section {
            sexRow
            numberRow("Weight", unit: "kg", text: $weightStr, placeholder: "70", field: .weight)
            numberRow("Height", unit: "cm", text: $heightStr, placeholder: "175", field: .height, optional: true)
            numberRow("Birth year", unit: nil, text: $birthYearStr, placeholder: "1995", field: .birthYear, optional: true)
        } header: {
            Text("Body")
        } footer: {
            if let fieldError {
                Text(fieldError)
                    .foregroundStyle(AppColors.danger)
            }
        }
        .settingsRows()
    }

    private var sexRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Biological sex")
                .foregroundStyle(AppColors.text)
            Picker("Biological sex", selection: sexBinding) {
                ForEach(Sex.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        .padding(.vertical, 6)
    }

    private var sexBinding: Binding<Sex> {
        Binding(
            get: { appState.userProfile.sex },
            set: { sex in appState.updateSetting { $0.sex = sex } }
        )
    }

    private func numberRow(_ label: String, unit: String?, text: Binding<String>, placeholder: String,
                           field: Field, optional: Bool = false) -> some View {
        HStack {
            Text(label + (optional ? " (optional)" : ""))
                .foregroundStyle(optional ? AppColors.textSecondary : AppColors.text)
            Spacer(minLength: 8)
            TextField(placeholder, text: text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .focused($focused, equals: field)
                .foregroundStyle(AppColors.text)
                .frame(width: 72)
                .accessibilityLabel(label)
            if let unit {
                Text(unit)
                    .foregroundStyle(AppColors.textSecondary)
            }
        }
    }

    // MARK: Saving the number fields

    private static func wholeText(_ value: Double) -> String { "\(Int(value))" }

    private func loadFields() {
        let p = appState.userProfile
        weightStr = Self.wholeText(p.weightKg)
        heightStr = p.heightCm.map { Self.wholeText($0) } ?? ""
        birthYearStr = p.birthYear.map { "\($0)" } ?? ""
    }

    private func commit(_ field: Field) {
        switch field {
        case .weight: commitWeight()
        case .height: commitHeight()
        case .birthYear: commitBirthYear()
        }
    }

    private func commitWeight() {
        let saved = appState.userProfile.weightKg
        // Left as it was shown: nothing to save, even when the saved weight has decimals.
        guard weightStr != Self.wholeText(saved) else { return }
        guard let weight = BodyFieldRules.weight(weightStr) else {
            fieldError = "Weight must be between 30 and 300 kg."
            weightStr = Self.wholeText(saved)
            return
        }
        fieldError = nil
        appState.updateSetting { $0.weightKg = weight }
        weightStr = Self.wholeText(weight)
    }

    private func commitHeight() {
        let savedText = appState.userProfile.heightCm.map { Self.wholeText($0) } ?? ""
        guard heightStr != savedText else { return }
        switch BodyFieldRules.height(heightStr) {
        case .value(let height):
            fieldError = nil
            appState.updateSetting { $0.heightCm = height }
        case .cleared:
            fieldError = nil
            appState.updateSetting { $0.heightCm = nil }
        case .rejected:
            fieldError = "Height must be between 100 and 250 cm."
            heightStr = savedText
        }
    }

    private func commitBirthYear() {
        let savedText = appState.userProfile.birthYear.map { "\($0)" } ?? ""
        guard birthYearStr != savedText else { return }
        let currentYear = Calendar.current.component(.year, from: Date())
        switch BodyFieldRules.birthYear(birthYearStr, currentYear: currentYear) {
        case .value(let year):
            fieldError = nil
            appState.updateSetting { $0.birthYear = year }
        case .cleared:
            fieldError = nil
            appState.updateSetting { $0.birthYear = nil }
        case .rejected:
            fieldError = "Birth year must be between 1901 and \(currentYear - 1)."
            birthYearStr = savedText
        }
    }
}

/// Country, driver type and the drink-drive limit they give, or a manual limit when no
/// country is set, and whether to look for the country on launch. Each choice saves at once.
private struct DrivingLimitSettingsSection: View {
    @EnvironmentObject var appState: AppState

    private var profile: UserProfile { appState.userProfile }

    var body: some View {
        Section {
            countryRow
            driverTypeRow
            if let country = LegalBACLimits.find(profile.countryCode) {
                resolvedLimitRow(country)
            } else {
                manualLimitRow
            }
            SettingsSwitch(
                title: "Detect my country",
                subtitle: "When you open Tracksip in another country, offer to switch to its limit.",
                isOn: detectCountryBinding
            )
        } header: {
            Text("Country & driving")
        }
        .settingsRows()
    }

    private var countryRow: some View {
        HStack {
            Text("Country")
                .foregroundStyle(AppColors.text)
            Spacer(minLength: 8)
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
                        HStack {
                            Text("\(c.flagEmoji)  \(c.name)")
                            Spacer()
                            Text(String(format: "%.2f%%", c.general))
                        }
                    }
                }
            } label: {
                countryMenuLabel
            }
        }
    }

    private var countryMenuLabel: some View {
        HStack(spacing: 6) {
            if let c = LegalBACLimits.find(profile.countryCode) {
                Text(c.flagEmoji)
                Text(c.name)
                    .foregroundStyle(AppColors.textSecondary)
            } else {
                Image(systemName: "globe")
                    .foregroundStyle(AppColors.textTertiary)
                Text("Not set")
                    .foregroundStyle(AppColors.textSecondary)
            }
            Image(systemName: "chevron.up.chevron.down")
                .font(.footnote)
                .foregroundStyle(SettingsStyle.chevron)
        }
    }

    private var driverTypeRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Driver type")
                .foregroundStyle(AppColors.text)
            HStack(spacing: 8) {
                ForEach(DriverType.allCases, id: \.self) { d in
                    driverButton(d)
                }
            }
            Text(profile.driverType.sub)
                .font(.footnote)
                .foregroundStyle(AppColors.textSecondary)
        }
        .padding(.vertical, 6)
    }

    private func driverButton(_ d: DriverType) -> some View {
        let selected = profile.driverType == d
        return Button {
            appState.updateSetting { $0.driverType = d }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: d.icon)
                    .font(.system(size: 17, weight: .semibold))
                Text(d.displayName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(selected ? SettingsStyle.tile : Color.clear)
            .foregroundStyle(selected ? AppColors.text : AppColors.textSecondary)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected ? AppColors.textSecondary : SettingsStyle.tile, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        // Plain, so each of the three takes its own taps inside the one row.
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func resolvedLimitRow(_ country: LegalBACLimit) -> some View {
        let resolved = country.limit(for: profile.driverType)
        let zero = resolved == 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: zero ? "nosign" : "checkmark.shield.fill")
                    .foregroundStyle(zero ? AppColors.danger : AppColors.textSecondary)
                    .accessibilityHidden(true)
                Text("Your drink-drive limit")
                    .foregroundStyle(AppColors.text)
                Spacer(minLength: 8)
                Text(zero ? "Zero tolerance" : String(format: "%.2f%% BAC", resolved))
                    .font(.body.monospacedDigit().weight(.semibold))
                    .foregroundStyle(zero ? AppColors.danger : AppColors.textSecondary)
            }
            if let note = country.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(AppColors.textSecondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var manualLimitRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("BAC limit")
                .foregroundStyle(AppColors.text)
            Picker("BAC limit", selection: manualLimitBinding) {
                Text("0.00%").tag(0.00)
                Text("0.02%").tag(0.02)
                Text("0.03%").tag(0.03)
                Text("0.05%").tag(0.05)
                Text("0.08%").tag(0.08)
            }
            .pickerStyle(.segmented)
            Text("Pick a country above to auto-apply the local limit.")
                .font(.footnote)
                .foregroundStyle(AppColors.textSecondary)
        }
        .padding(.vertical, 6)
    }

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
    @State private var notificationPrefsLoaded = false

    @State private var drinksPerHour = 2
    @State private var caloriesPerNight = 800
    @State private var waterReminderInterval = 25
    /// The numbers' save, waiting for the steppers and the slider to settle.
    @State private var pendingNumbersSave: Task<Void, Never>?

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

    /// Optimistic: flips at once, saves one key with merge, and flips back with a
    /// notice if the save fails (unless the user has flipped it again since).
    private func prefBinding(_ key: String, _ value: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { value.wrappedValue },
            set: { newValue in
                value.wrappedValue = newValue
                Task {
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
                stepperRow("Calories per night", value: caloriesPerNightBinding, range: 200...2000, step: 10)
                    .guideHighlight(guideTarget == .calories)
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
            set: { drinksPerHour = $0; scheduleNumbersSave() }
        )
    }

    private var caloriesPerNightBinding: Binding<Int> {
        Binding(
            get: { caloriesPerNight },
            set: { caloriesPerNight = $0; scheduleNumbersSave() }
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
            set: { waterReminderInterval = Int($0); scheduleNumbersSave() }
        )
    }

    // MARK: Mornings

    private var morningsSection: some View {
        Section {
            NavigationLink {
                AIFeaturesSettingsView()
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

    private func scheduleNumbersSave() {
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
        let p = appState.userProfile
        // The interval is only kept while push reminders are on.
        let interval: Int? = p.waterReminderIntervalMinutes == nil ? nil : waterReminderInterval
        guard p.notifications.drinksPerHour != drinksPerHour
                || p.notifications.caloriesPerNight != caloriesPerNight
                || p.waterReminderIntervalMinutes != interval else { return }
        let drinks = drinksPerHour
        let calories = caloriesPerNight
        appState.updateSetting {
            $0.notifications.drinksPerHour = drinks
            $0.notifications.caloriesPerNight = calories
            $0.waterReminderIntervalMinutes = interval
        }
    }
}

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

// MARK: - Lock Screen & haptics

struct LockScreenHapticsSettingsView: View {
    @EnvironmentObject var appState: AppState

    private var lockScreenNames: String {
        let names = appState.userProfile.liveActivityDrinkIds.compactMap { id in
            appState.allDrinkTypes.first { $0.id == id }?.name
        }
        return names.isEmpty ? "None selected" : names.joined(separator: ", ")
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    LockScreenPickerView()
                        .environmentObject(appState)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lock Screen drinks")
                            .foregroundStyle(AppColors.text)
                        Text(lockScreenNames)
                            .font(.subheadline)
                            .foregroundStyle(AppColors.textSecondary)
                            .lineLimit(1)
                    }
                }
            } header: {
                Text("Lock Screen")
            }
            .settingsRows()

            Section {
                SettingsSwitch(
                    title: "Haptics",
                    subtitle: "Vibration feedback as you log drinks and track your night",
                    isOn: appState.settingBinding(\.hapticsEnabled)
                )
            } header: {
                Text("Feedback")
            }
            .settingsRows()
        }
        .settingsList()
        .navigationTitle("Lock Screen & haptics")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Supporting Views

private struct ProfileSection<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColors.accent)
                Text(title.uppercased())
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppColors.textTertiary)
                    .kerning(0.8)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 6)

            VStack(alignment: .leading, spacing: 14) {
                content()
            }
            .padding(16)
            .background(AppColors.surface)
            .cornerRadius(16)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(AppColors.border, lineWidth: 1))
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
    }
}

private struct ProfileDivider: View {
    var body: some View {
        Divider()
            .background(AppColors.border)
            .padding(.vertical, 2)
    }
}

// MARK: - Lock Screen Picker

struct LockScreenPickerView: View {
    @EnvironmentObject var appState: AppState
    @State private var selectedIds: [String] = []

    var body: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 6) {
                    Text("Your Lock Screen and Dynamic Island show the same Quick Picks as the drink list: the night's latest drinks first, then your favorites, then the drinks you choose here.")
                        .font(.system(size: 16))
                        .foregroundStyle(AppColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.top, 16)
                        .padding(.bottom, 8)

                    // Selected slots preview
                    HStack(spacing: 0) {
                        ForEach(0..<3, id: \.self) { slot in
                            let id = slot < selectedIds.count ? selectedIds[slot] : nil
                            let dt = id.flatMap { i in appState.allDrinkTypes.first { $0.id == i } }
                            SlotPreview(drinkType: dt, position: slot + 1)
                                .frame(maxWidth: .infinity)
                            if slot < 2 {
                                Rectangle()
                                    .fill(AppColors.border)
                                    .frame(width: 1, height: 60)
                            }
                        }
                    }
                    .padding(.vertical, 16)
                    .premiumCard(radius: 16)
                    .padding(.horizontal)
                    .padding(.bottom, 8)

                    // All drinks list
                    ProfileSection(title: "All Drinks", icon: "wineglass.fill") {
                        ForEach(Array(appState.allDrinkTypes.enumerated()), id: \.element.id) { idx, dt in
                            if idx > 0 { ProfileDivider() }
                            Button {
                                if selectedIds.contains(dt.id) {
                                    selectedIds.removeAll { $0 == dt.id }
                                } else if selectedIds.count < 3 {
                                    selectedIds.append(dt.id)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        Circle()
                                            .fill(AppColors.accentDim)
                                            .frame(width: 34, height: 34)
                                        Image(systemName: dt.sfSymbol)
                                            .font(.system(size: 17))
                                            .foregroundStyle(AppColors.accent)
                                    }
                                    Text(dt.name)
                                        .font(.system(size: 17))
                                        .foregroundStyle(AppColors.text)
                                    Spacer()
                                    if selectedIds.contains(dt.id) {
                                        let pos = (selectedIds.firstIndex(of: dt.id) ?? 0) + 1
                                        Text("\(pos)")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(.black)
                                            .frame(width: 24, height: 24)
                                            .background(AppColors.accent)
                                            .clipShape(Circle())
                                    } else if selectedIds.count >= 3 {
                                        Image(systemName: "circle")
                                            .font(.system(size: 22))
                                            .foregroundStyle(AppColors.border)
                                    } else {
                                        Image(systemName: "plus.circle")
                                            .font(.system(size: 22))
                                            .foregroundStyle(AppColors.textTertiary)
                                    }
                                }
                            }
                        }
                    }

                    Color.clear.frame(height: 24)
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("Lock Screen Drinks")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            selectedIds = Array(appState.userProfile.liveActivityDrinkIds.prefix(3))
        }
        .onChange(of: selectedIds) { _, newValue in
            var profile = appState.userProfile
            profile.liveActivityDrinkIds = newValue
            appState.updateUserProfile(profile)
        }
    }
}

private struct SlotPreview: View {
    let drinkType: DrinkType?
    let position: Int

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(drinkType != nil ? AppColors.accent.opacity(0.15) : AppColors.border.opacity(0.3))
                    .frame(width: 44, height: 44)
                if let dt = drinkType {
                    Image(systemName: dt.sfSymbol)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(AppColors.accent)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 18))
                        .foregroundStyle(AppColors.textTertiary)
                }
            }
            if let dt = drinkType {
                Text(dt.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AppColors.text)
                    .lineLimit(1)
            } else {
                Text("Empty")
                    .font(.system(size: 13))
                    .foregroundStyle(AppColors.textTertiary)
            }
            Text("\(position)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(drinkType != nil ? .black : AppColors.textTertiary)
                .frame(width: 15, height: 15)
                .background(drinkType != nil ? AppColors.accent : AppColors.border)
                .clipShape(Circle())
        }
    }
}

// MARK: - Auth View

struct AuthView: View {
    @EnvironmentObject var firebase: FirebaseManager
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    /// Which field the keyboard is on, so Return walks the form instead of
    /// dropping the keyboard on the user and leaving them to aim by hand.
    private enum Field { case name, email, password }
    @FocusState private var focused: Field?

    @State private var name             = ""
    @State private var email            = ""
    @State private var password         = ""
    @State private var isSignUp:        Bool
    @State private var isLoading        = false
    @State private var errorMsg: String? = nil
    @State private var showVerification   = false
    @State private var showForgotPassword = false

    /// `startOnSignUp` comes from whichever button got the user here, so
    /// "Create Account" opens the create-account form. See `Route.auth`.
    init(startOnSignUp: Bool = false) {
        _isSignUp = State(initialValue: startOnSignUp)
    }

    // MARK: - Form rules
    //
    // Kept static and free of view state so the tests can reach them; the
    // view owns only the storage. Same shape as `FirebaseManager.isUsableSession`.

    /// Keyboards, password managers and pasted text all like to leave a space
    /// on the end of an address. Firebase rejects that as a malformed email and
    /// the user sees no reason why, so normalise before it ever goes out.
    nonisolated static func normalizedEmail(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Firebase will not accept a password under six characters, so say that
    /// up front rather than leaving a dead grey button and no explanation.
    nonisolated static let minimumPasswordLength = 6

    nonisolated static func canSubmit(
        email: String, password: String, name: String,
        isSignUp: Bool, isLoading: Bool
    ) -> Bool {
        guard !isLoading, !normalizedEmail(email).isEmpty else { return false }
        if isSignUp {
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return password.count >= minimumPasswordLength
        }
        // Signing in only has to match what is already stored; holding an
        // existing user to today's minimum would lock them out of their account.
        return !password.isEmpty
    }

    /// Shown under the password field while signing up, so the disabled button
    /// is never a mystery.
    nonisolated static func passwordHint(password: String, isSignUp: Bool) -> String? {
        guard isSignUp, !password.isEmpty, password.count < minimumPasswordLength else { return nil }
        return "Use at least \(minimumPasswordLength) characters."
    }

    var body: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 8) {
                        Image(systemName: "person.circle.fill")
                            .font(.system(size: 52))
                            .foregroundStyle(AppColors.accent)
                        Text(isSignUp ? "Create Account" : "Sign In")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(AppColors.text)
                        Text("Sync your nights across devices")
                            .font(.system(size: 17))
                            .foregroundStyle(AppColors.textSecondary)
                    }
                    .padding(.top, 40)

                    // MARK: Apple Sign In
                    SignInWithAppleButton(.continue) { request in
                        AppleSignInCoordinator.shared.configure(request: request)
                    } onCompletion: { result in
                        Task {
                            isLoading = true
                            errorMsg = nil
                            do {
                                let credential = try AppleSignInCoordinator.shared.handle(result: result)
                                try await firebase.signInWithCredential(credential)
                                appState.shouldShowAuth = false
                                dismiss()
                            } catch {
                                let nsError = error as NSError
                                if nsError.domain != ASAuthorizationError.errorDomain
                                    || nsError.code != ASAuthorizationError.canceled.rawValue {
                                    errorMsg = friendlyAuthError(error)
                                }
                            }
                            isLoading = false
                        }
                    }
                    .signInWithAppleButtonStyle(.white)
                    .frame(height: 50)
                    .cornerRadius(14)
                    .disabled(isLoading)

                    // MARK: Google Sign In
                    Button {
                        Task {
                            isLoading = true
                            do {
                                let plistPath = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist")
                                let plistDict = plistPath.flatMap { NSDictionary(contentsOfFile: $0) }
                                guard let clientID = plistDict?["CLIENT_ID"] as? String else {
                                    errorMsg = "CLIENT_ID not found in GoogleService-Info.plist — make sure the plist is added to the app target."
                                    isLoading = false; return
                                }
                                GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
                                // Same anchor the delete-account re-auth uses: the
                                // top-most controller, once anything mid-dismissal
                                // has gone. The root alone is wrong whenever this
                                // view is itself inside a sheet.
                                let anchor = try await FirebaseManager.presentationAnchor()
                                let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: anchor)
                                guard let idToken = result.user.idToken?.tokenString else {
                                    errorMsg = "Google did not return an ID token. Please try again."
                                    isLoading = false; return
                                }
                                let credential = GoogleAuthProvider.credential(
                                    withIDToken: idToken,
                                    accessToken: result.user.accessToken.tokenString
                                )
                                try await firebase.signInWithCredential(credential)
                                appState.shouldShowAuth = false
                                dismiss()
                            } catch let error as NSError
                                where error.domain == googleSignInErrorDomain && error.code == -5 {
                                // Backing out of the Google sheet is a choice,
                                // not a failure. The Apple button above already
                                // stays quiet when cancelled; this one used to
                                // answer with an error the user had just caused
                                // on purpose.
                            } catch {
                                errorMsg = friendlyAuthError(error)
                            }
                            isLoading = false
                        }
                    } label: {
                        HStack(spacing: 10) {
                            GoogleGLogo()
                                .frame(width: 20, height: 20)
                            Text("Continue with Google")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Color(red: 0.26, green: 0.26, blue: 0.26))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color.white)
                        .cornerRadius(14)
                    }
                    .disabled(isLoading)

                    HStack {
                        Rectangle().fill(AppColors.border).frame(height: 1)
                        Text("or").font(.system(size: 15)).foregroundStyle(AppColors.textTertiary)
                        Rectangle().fill(AppColors.border).frame(height: 1)
                    }

                    // MARK: Email / Password
                    VStack(spacing: 12) {
                        if isSignUp {
                            TextField("Name", text: $name)
                                .textContentType(.name)
                                .textInputAutocapitalization(.words)
                                .focused($focused, equals: .name)
                                .submitLabel(.next)
                                .onSubmit { focused = .email }
                                .authInput()
                        }
                        TextField("Email", text: $email)
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused, equals: .email)
                            .submitLabel(.next)
                            .onSubmit { focused = .password }
                            .authInput()
                        SecureField("Password", text: $password)
                            .textContentType(isSignUp ? .newPassword : .password)
                            .focused($focused, equals: .password)
                            .submitLabel(.go)
                            .onSubmit { if canSubmit { Task { await submit() } } }
                            .authInput()

                        if let hint = Self.passwordHint(password: password, isSignUp: isSignUp) {
                            Text(hint)
                                .font(.system(size: 15))
                                .foregroundStyle(AppColors.textTertiary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    if let err = errorMsg {
                        Text(err).font(.system(size: 16)).foregroundStyle(AppColors.danger).multilineTextAlignment(.center)
                    }

                    Button { Task { await submit() } } label: {
                        HStack(spacing: 8) {
                            if isLoading { ProgressView().tint(.black).scaleEffect(0.8) }
                            Text(isSignUp ? "Create Account" : "Sign In")
                                .font(.system(size: 18, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(canSubmit ? AppColors.accent : AppColors.accentDim)
                        .foregroundStyle(.black)
                        .cornerRadius(14)
                    }
                    .disabled(!canSubmit)

                    Button {
                        withAnimation { isSignUp.toggle(); errorMsg = nil; name = "" }
                        // Land on the field that just appeared rather than
                        // leaving the user to hunt for where to type next.
                        focused = isSignUp ? .name : .email
                    } label: {
                        Text(isSignUp ? "Already have an account? Sign In" : "No account? Create one")
                            .font(.system(size: 17))
                            .foregroundStyle(AppColors.accent)
                    }

                    if !isSignUp {
                        Button {
                            showForgotPassword = true
                        } label: {
                            Text("Forgot password?")
                                .font(.system(size: 17))
                                .foregroundStyle(AppColors.textSecondary)
                        }
                    }

                    // When this view is the full-screen gate (after a sign-out or
                    // account deletion) there is nothing behind it to go back to,
                    // so it needs its own way out. Without it a failing sign-in
                    // leaves the app unreachable.
                    if appState.shouldShowAuth {
                        Button {
                            appState.shouldShowAuth = false
                        } label: {
                            Text("Not now")
                                .font(.system(size: 17))
                                .foregroundStyle(AppColors.textSecondary)
                        }
                        .padding(.top, 4)
                    }

                    Spacer(minLength: 40)
                }
                .padding()
            }
        }
        .navigationTitle(isSignUp ? "Create Account" : "Sign In")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showForgotPassword) {
            ForgotPasswordView()
                .environmentObject(firebase)
        }
        .fullScreenCover(isPresented: $showVerification) {
            // The account was created under the normalized address, so the
            // verification screen has to sign in with that one, not what is
            // still sitting in the field.
            EmailVerificationView(email: Self.normalizedEmail(email), password: password) {
                Task {
                    appState.shouldShowAuth = false
                    showVerification = false
                    dismiss()
                }
            }
            .environmentObject(firebase)
        }
    }

    private var canSubmit: Bool {
        Self.canSubmit(email: email, password: password, name: name,
                       isSignUp: isSignUp, isLoading: isLoading)
    }

    private func submit() async {
        focused = nil
        isLoading = true; errorMsg = nil
        let address = Self.normalizedEmail(email)
        do {
            if isSignUp {
                try await firebase.signUp(
                    email: address, password: password,
                    displayName: name.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                showVerification = true
            } else {
                try await firebase.signIn(email: address, password: password)
                appState.shouldShowAuth = false
                dismiss()
            }
        } catch {
            let msg = friendlyAuthError(error)
            if msg.contains("verify your email") {
                showVerification = true
            } else {
                errorMsg = msg
            }
        }
        isLoading = false
    }
}

private extension View {
    func authInput() -> some View {
        self
            .padding(14)
            .background(AppColors.surface)
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(AppColors.border, lineWidth: 1))
            .foregroundStyle(AppColors.text)
    }
}

// MARK: - Which build this is

/// The marketing version is the same across every build of a release, so on its
/// own it cannot tell a TestFlight build from the App Store one. The build
/// number is what actually identifies it, and it is the thing worth putting in
/// a bug report.
enum AppVersion {
    static var current: String {
        format(
            shortVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        )
    }

    /// The line at the foot of Settings: "Tracksip 1.0.12 (202611300618)".
    static var settingsFooter: String {
        footer(
            shortVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        )
    }

    /// Split from `current` so the shape is pinned by tests rather than by
    /// whatever the test bundle happens to carry in its own Info.plist.
    nonisolated static func format(shortVersion: String?, build: String?) -> String {
        "Version " + versionAndBuild(shortVersion: shortVersion, build: build)
    }

    nonisolated static func footer(shortVersion: String?, build: String?) -> String {
        "Tracksip " + versionAndBuild(shortVersion: shortVersion, build: build)
    }

    private nonisolated static func versionAndBuild(shortVersion: String?, build: String?) -> String {
        let version = shortVersion.flatMap { $0.isEmpty ? nil : $0 } ?? "—"
        guard let build, !build.isEmpty else { return version }
        return "\(version) (\(build))"
    }
}
