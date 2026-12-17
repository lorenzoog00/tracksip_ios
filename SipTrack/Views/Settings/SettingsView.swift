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

// MARK: - Root sections

/// The profile card. Signed out, it opens sign-in (the friends store never loads a
/// profile then, so "Connecting…" would never end). Before a username exists it says so
/// and opens Social, whose first screen is the username form. Before the profile has
/// loaded (offline at a cold start, say), a plain row: a missing profile is not
/// "no username" yet.
private struct SettingsHeaderSection: View {
    @EnvironmentObject var appState: AppState
    @Environment(Router.self) private var router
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
                    router.selectedTab = .social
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
                    FriendsListScreen()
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
