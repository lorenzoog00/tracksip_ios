import SwiftUI
import UIKit

// MARK: - Settings

/// Everything the user can change, in one place. The Settings tab's root, also opened by
/// the Nights header and `Route.profile`. Each row pushes its own page, and every switch
/// saves as it flips: there is no Save button anywhere in Settings.
struct SettingsView: View {
    @EnvironmentObject private var firebase: FirebaseManager
    /// The Settings tab's stack has no `Route` table of its own, so Settings brings one as
    /// its root: Getting Started and its "Show me" links are `Route`s. The night routes in
    /// it open on Nights (`RouteHost`).
    private let registersRoutes: Bool

    init(registersRoutes: Bool = false) {
        self.registersRoutes = registersRoutes
    }

    var body: some View {
        List {
            SettingsHeaderSection()
            // Nothing to buy while the whole app is free.
            if !StoreManager.everyoneHasPro {
                SettingsProSection()
            }
            SettingsYouSection()
            SettingsAppSection()
            SettingsHelpSection()
            SettingsVersionFooter()
        }
        .settingsList()
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
        .modifier(RouteDestinations(isEnabled: registersRoutes))
        // The Account row says whether a phone is added: a number added or removed on
        // another phone shows here too, not only once Account is opened.
        .task { await firebase.refreshPhoneNumber() }
    }
}

/// One Settings page by name, for `Route.settings` and `Route.guidedProfile`.
struct SettingsPageView: View {
    let page: SettingsPage
    var guideTarget: ProfileGuideTarget? = nil

    var body: some View {
        switch page {
        case .editProfile:
            EditProfileSettingsView()
        case .account:
            AccountSettingsView()
        case .bodyAndLimits:
            BodyLimitsSettingsView()
        case .aiFeatures:
            AIFeaturesSettingsView(guideTarget: guideTarget)
        case .notifications:
            NotificationsSettingsView(guideTarget: guideTarget)
        case .privacy:
            PrivacySettingsView()
        case .lockScreenAndHaptics:
            LockScreenHapticsSettingsView()
        }
    }
}

/// The `Route` table for the Settings and Search tabs' stacks. Settings, its pages and
/// Getting Started push here; a night screen never does (`RouteHost.opensOnNights`): it
/// opens on Nights.
struct RouteDestinations: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.navigationDestination(for: Route.self) { route in
                if RouteHost.social.pushes(route) {
                    RouteDestinationView(route: route, host: .social)
                } else {
                    OpenOnNights(route: route)
                }
            }
        } else {
            content
        }
    }
}

/// A night route that reached another tab's stack anyway (links there send it straight to
/// Nights; this is the backstop): hands it to Nights, which switches tabs, then pops
/// itself once the push has finished and that tab is out of sight.
private struct OpenOnNights: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let route: Route

    var body: some View {
        AppColors.background
            .ignoresSafeArea()
            .task {
                appState.pendingEventRoute = route
                // A pop during the push animation can be dropped.
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                dismiss()
            }
    }
}

// MARK: - Root sections

/// The profile card. Signed out, it opens sign-in (the friends store never loads a
/// profile then, so "Connecting…" would never end). Before a username exists it says so
/// and opens Social, whose first screen is the username form. Before the profile has
/// loaded (offline at a cold start, say), a plain row: a missing profile is not
/// "no username" yet.
private struct SettingsHeaderSection: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var firebase: FirebaseManager

    var body: some View {
        Section {
            if !firebase.isSignedIn {
                NavigationLink {
                    AuthView(startOnSignUp: false)
                        .endsAboveAppTabBar()
                } label: {
                    SettingsPlaceholderHeader(title: "Sign in", subtitle: "To post photos and see friends",
                                              showsChevron: false)
                }
            } else if let me = friends.myProfile {
                NavigationLink {
                    EditProfileSettingsView()
                        .endsAboveAppTabBar()
                } label: {
                    SettingsProfileHeader(profile: me)
                }
            } else if !friends.profileLoaded {
                SettingsPlaceholderHeader(title: "Your profile", subtitle: "Connecting…", showsChevron: false)
            } else {
                Button {
                    appState.selectedTab = .social
                } label: {
                    SettingsPlaceholderHeader(title: "Choose a username", subtitle: "So friends can find you")
                }
            }
        }
        .settingsRows()
    }
}

private struct SettingsProfileHeader: View {
    let profile: FriendProfile

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(profile: profile, size: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(profile.name ?? "@\(profile.username)")
                    .font(.headline)
                    .foregroundStyle(AppColors.text)
                Text(SettingsCopy.headerSubtitle(username: profile.username, hasName: profile.name != nil))
                    .font(.subheadline)
                    .foregroundStyle(AppColors.textSecondary)
            }
            .lineLimit(1)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// The profile card without a profile: "Choose a username", or a plain "Connecting…"
/// before the profile has loaded.
private struct SettingsPlaceholderHeader: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    var showsChevron = true

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "person.fill")
                .font(.system(size: 24))
                .foregroundStyle(AppColors.textSecondary)
                .frame(width: 54, height: 54)
                .background(SettingsStyle.tile, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(AppColors.text)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(AppColors.textSecondary)
            }
            Spacer(minLength: 8)
            if showsChevron {
                SettingsChevron()
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct SettingsProSection: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Section {
            NavigationLink {
                ProView(presentation: .pushed)
                    .endsAboveAppTabBar()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "sparkle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppColors.background)
                        .frame(width: 32, height: 32)
                        .background(AppColors.accent, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .accessibilityHidden(true)
                    Text("Tracksip Pro")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppColors.text)
                    Spacer(minLength: 8)
                    Text(SettingsCopy.proDetail(isPro: appState.isPro))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppColors.accent)
                }
            }
            .listRowBackground(SettingsStyle.proBackground)
        }
    }
}

private struct SettingsYouSection: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var firebase: FirebaseManager

    private var accountDetail: String {
        SettingsCopy.accountDetail(isSignedIn: firebase.isSignedIn, hasPhone: firebase.phoneNumber != nil)
    }

    var body: some View {
        Section {
            if friends.myProfile != nil {
                NavigationLink {
                    MyFriendsView()
                        .endsAboveAppTabBar()
                } label: {
                    SettingsRowLabel(icon: "person.2.fill", title: "Friends", detail: "\(friends.friends.count)")
                }
            }
            NavigationLink {
                AccountSettingsView()
                    .endsAboveAppTabBar()
            } label: {
                SettingsRowLabel(icon: "person.crop.circle", title: "Account", detail: accountDetail)
            }
            NavigationLink {
                BodyLimitsSettingsView()
                    .endsAboveAppTabBar()
            } label: {
                SettingsRowLabel(icon: "waveform.path.ecg", title: "Body & limits",
                                 detail: SettingsCopy.bodyDetail(appState.userProfile))
            }
        } header: {
            Text("You")
        }
        .settingsRows()
    }
}

private struct SettingsAppSection: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Section {
            NavigationLink {
                AIFeaturesSettingsView()
                    .endsAboveAppTabBar()
            } label: {
                SettingsRowLabel(icon: "sparkles", goldIcon: true, title: "AI features",
                                 detail: SettingsCopy.aiDetail(enabled: appState.userProfile.aiReportsEnabled))
            }
            NavigationLink {
                NotificationsSettingsView()
                    .endsAboveAppTabBar()
            } label: {
                SettingsRowLabel(icon: "bell.fill", title: "Notifications")
            }
            NavigationLink {
                PrivacySettingsView()
                    .endsAboveAppTabBar()
            } label: {
                SettingsRowLabel(icon: "lock.fill", title: "Privacy")
            }
            NavigationLink {
                LockScreenHapticsSettingsView()
                    .endsAboveAppTabBar()
            } label: {
                SettingsRowLabel(icon: "iphone", title: "Lock Screen & haptics")
            }
            SettingsSwitch(icon: "flame.fill", title: "Calories", subtitle: "Off hides them everywhere in the app",
                           isOn: appState.settingBinding(\.showCalories))
        } header: {
            Text("App")
        }
        .settingsRows()
    }
}

private struct SettingsHelpSection: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Section {
            if appState.currentUserId != nil {
                // A Route, so its own "Show me" links stay on the same stack.
                NavigationLink(value: Route.gettingStarted) {
                    SettingsRowLabel(title: "Getting started")
                }
            }
            NavigationLink {
                LearnView()
                    .endsAboveAppTabBar()
            } label: {
                SettingsRowLabel(title: "Alcohol & BAC guide")
            }
            Link(destination: SettingsLinks.privacyPolicy) {
                SettingsExternalRow(title: "Privacy Policy")
            }
            Link(destination: SettingsLinks.termsOfUse) {
                SettingsExternalRow(title: "Terms of Use")
            }
        } header: {
            Text("Help")
        }
        .settingsRows()

        // Hidden admin tools, shown only to `AdminAccess.uids`. The server checks its
        // own admin list on every call, so this only hides the row.
        if AdminAccess.canReviewPhotos(uid: appState.currentUserId) {
            Section {
                NavigationLink {
                    PhotoReviewView()
                        .endsAboveAppTabBar()
                } label: {
                    SettingsRowLabel(title: "Review photos")
                }
            } header: {
                Text("Admin")
            }
            .settingsRows()
        }
    }
}

/// Which build this actually is.
///
/// Without it there is no way to tell a TestFlight build from the App Store one from
/// inside the app, and a fix that is sitting in TestFlight looks exactly like a fix
/// that does not work. Tap to copy, so a bug report can say which build it came from.
private struct SettingsVersionFooter: View {
    @State private var versionCopied = false

    var body: some View {
        Section {
            Button {
                copyVersion()
            } label: {
                Text(versionCopied ? "Copied" : AppVersion.settingsFooter)
                    .font(.footnote)
                    .foregroundStyle(versionCopied ? AppColors.accent : SettingsStyle.chevron)
                    .frame(maxWidth: .infinity)
            }
            .accessibilityLabel("App version \(AppVersion.current). Double tap to copy.")
            .listRowBackground(Color.clear)
        }
    }

    private func copyVersion() {
        UIPasteboard.general.string = AppVersion.current
        withAnimation(.easeOut(duration: 0.15)) { versionCopied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeOut(duration: 0.2)) { versionCopied = false }
        }
    }
}

// MARK: - Shared pieces

enum SettingsStyle {
    static let rowHeight: CGFloat = 52
    static let separator = Color(hex: "#22222E")
    static let tile = Color(hex: "#22222E")
    static let goldTile = Color(hex: "#2A2312")
    static let proBackground = Color(hex: "#1A160D")
    static let chevron = Color(hex: "#5C5C68")
    /// Switches are the system green; gold is kept for Pro and AI.
    static let switchTint = Color.green
}

enum SettingsLinks {
    static let privacyPolicy = URL(string: "https://tracksip.online/policy")!
    static let termsOfUse = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let anthropicPrivacy = URL(string: "https://www.anthropic.com/legal/privacy")!
}

/// The words on Settings rows, kept out of the views so the tests can reach them.
enum SettingsCopy {
    static func proDetail(isPro: Bool) -> String {
        isPro ? "Member" : "Upgrade"
    }

    static func accountDetail(isSignedIn: Bool, hasPhone: Bool) -> String {
        guard isSignedIn else { return "Sign in" }
        return hasPhone ? "Phone added" : "Add phone"
    }

    /// "62 kg · 0.08%": the weight and the limit warnings use, which is the country's
    /// limit for the driver type once a country is set.
    static func bodyDetail(_ profile: UserProfile) -> String {
        "\(Int(profile.weightKg)) kg · " + String(format: "%.2f%%", profile.resolvedBACLimit)
    }

    static func aiDetail(enabled: Bool?) -> String {
        enabled == true ? "On" : "Off"
    }

    /// Under the name on the profile card. With no name the @username is the title, so
    /// it isn't repeated here.
    static func headerSubtitle(username: String, hasName: Bool) -> String {
        hasName ? "@\(username) · Edit profile" : "Edit profile"
    }
}

/// What typing into a number field on Body & limits means once the field is left.
enum FieldCommit<Value: Equatable>: Equatable {
    case value(Value)
    /// Left empty: an optional field goes back to not set.
    case cleared
    /// Not a value the field takes; the saved one stays.
    case rejected
}

/// The same limits the old Save Changes applied, now checked when a field is left, so
/// a half-typed number is never saved.
enum BodyFieldRules {
    /// Whether leaving a field saves it: only when it was typed in since it was tapped, and
    /// now differs from what's saved. Settings is open on both tabs at once, so a page's
    /// copy can be older than the saved value; tapping in and out must not write it back.
    static func shouldCommit(text: String, atFocus: String, saved: String) -> Bool {
        text != atFocus && text != saved
    }

    static func weight(_ text: String) -> Double? {
        guard let weight = Double(text), weight >= 30, weight <= 300 else { return nil }
        return weight
    }

    static func height(_ text: String) -> FieldCommit<Double> {
        if text.isEmpty { return .cleared }
        guard let height = Double(text), height >= 100, height <= 250 else { return .rejected }
        return .value(height)
    }

    static func birthYear(_ text: String, currentYear: Int) -> FieldCommit<Int> {
        if text.isEmpty { return .cleared }
        guard let year = Int(text), year > 1900, year < currentYear else { return .rejected }
        return .value(year)
    }
}

extension AppState {
    /// One Settings change, saved at once. Keeps `bacLimit` on the country's limit, as
    /// the old Save Changes did, so code that reads it directly stays right.
    func updateSetting(_ change: (inout UserProfile) -> Void) {
        var profile = userProfile
        change(&profile)
        if let country = LegalBACLimits.find(profile.countryCode) {
            profile.bacLimit = country.limit(for: profile.driverType)
        }
        updateUserProfile(profile)
    }

    /// A switch bound to one profile setting, saved as it flips.
    func settingBinding(_ keyPath: WritableKeyPath<UserProfile, Bool>) -> Binding<Bool> {
        Binding(
            get: { self.userProfile[keyPath: keyPath] },
            set: { value in self.updateSetting { $0[keyPath: keyPath] = value } }
        )
    }
}

extension View {
    /// The look every Settings page shares: inset groups on the app background.
    func settingsList() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(AppColors.background)
            .environment(\.defaultMinListRowHeight, SettingsStyle.rowHeight)
    }

    /// Rows on the surface colour with the darker separators.
    func settingsRows() -> some View {
        listRowBackground(AppColors.surface)
            .listRowSeparatorTint(SettingsStyle.separator)
    }
}

/// A row's icon: a white glyph on a dark tile, or gold on gold for AI.
struct SettingsIcon: View {
    let systemName: String
    var gold = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(gold ? AppColors.accent : AppColors.text)
            .frame(width: 30, height: 30)
            .background(gold ? SettingsStyle.goldTile : SettingsStyle.tile,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Icon, title and a grey detail on the right. The chevron comes from the link.
struct SettingsRowLabel: View {
    var icon: String? = nil
    var goldIcon = false
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                SettingsIcon(systemName: icon, gold: goldIcon)
            }
            Text(title)
                .foregroundStyle(AppColors.text)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)
            }
        }
    }
}

/// A row that opens a web page.
struct SettingsExternalRow: View {
    let title: String

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(AppColors.text)
            Spacer(minLength: 8)
            Image(systemName: "arrow.up.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(SettingsStyle.chevron)
                .accessibilityHidden(true)
        }
    }
}

/// The chevron for a button row that doesn't push (a sheet, another tab).
struct SettingsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(SettingsStyle.chevron)
            .accessibilityHidden(true)
    }
}

/// A switch with an optional icon, and an optional line under its title.
struct SettingsSwitch: View {
    var icon: String? = nil
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var emphasized = false

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                if let icon {
                    SettingsIcon(systemName: icon)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .fontWeight(emphasized ? .semibold : .regular)
                        .foregroundStyle(AppColors.text)
                    if let subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(AppColors.textSecondary)
                    }
                }
            }
        }
        .tint(SettingsStyle.switchTint)
    }
}

/// The Getting Started arrow above the row it points at. Give it `.id(target)` so
/// the page can scroll to it.
struct SettingsGuideHint: View {
    let title: LocalizedStringKey

    var body: some View {
        Label(title, systemImage: "arrow.down")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppColors.accentWarm)
    }
}
