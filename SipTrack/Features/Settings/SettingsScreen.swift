import SwiftUI

// MARK: - Settings

/// Everything the user can change, in one place: the Settings tab's root, also opened by
/// the Nights header and `Route.profile`. The profile card opens Account; then what tracks
/// a night, who sees what, notifications, the permissions iOS holds, and help. Each row
/// opens its own page, and every switch saves as it flips: there is no Save button.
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
        SettingsScrollPage("Settings", largeTitle: true) {
            SettingsHeader()
            YourNightSection()
            WhoSeesWhatSection()
            SettingsSection {
                SettingsLinkRow("Notifications", icon: "bell.fill") {
                    NotificationsScreen()
                }
                SettingsLinkRow("Permissions", icon: "checkmark.shield.fill") {
                    PermissionsScreen()
                }
                SettingsLinkRow("Help", icon: "questionmark.circle.fill") {
                    HelpScreen()
                }
            }
        }
        .modifier(RouteDestinations(isEnabled: registersRoutes))
        // The profile card says whether a phone is added: a number added or removed on
        // another phone shows here too, not only once Account is opened.
        .task { await firebase.refreshPhoneNumber() }
    }
}

/// One Settings page by name, for `Route.settings` and `Route.guidedProfile`. The names
/// are older than the pages: Edit profile is now the top of Account, Body & limits is
/// Your body, Lock Screen & haptics is Lock Screen drinks (haptics is a switch on the root).
struct SettingsPageView: View {
    let page: SettingsPage
    var guideTarget: ProfileGuideTarget? = nil

    var body: some View {
        switch page {
        case .editProfile, .account:
            AccountScreen()
        case .bodyAndLimits:
            BodyScreen()
        case .aiFeatures:
            CoachScreen(guideTarget: guideTarget)
        case .notifications:
            NotificationsScreen(guideTarget: guideTarget)
        case .privacy:
            WhoSeesWhatScreen()
        case .lockScreenAndHaptics:
            LockScreenDrinksScreen()
        }
    }
}

// MARK: - The profile card

/// Avatar, name and @username, opening Account. Signed out, it opens sign-in (the friends
/// store never loads a profile then, so "Connecting…" would never end). Before a username
/// exists it says so and opens Social, whose first screen is the username form. Before the
/// profile has loaded (offline at a cold start, say), a plain card: a missing profile is
/// not "no username" yet.
private struct SettingsHeader: View {
    @Environment(Router.self) private var router
    @EnvironmentObject private var friends: FriendsStore
    @EnvironmentObject private var firebase: FirebaseManager

    var body: some View {
        SettingsSection {
            if !firebase.isSignedIn {
                NavigationLink {
                    AuthView(startOnSignUp: false)
                        .endsAboveAppTabBar()
                } label: {
                    SettingsHeaderCard(title: "Sign in", subtitle: "To post photos and see friends")
                }
                .buttonStyle(.dsListRow)
            } else if let me = friends.myProfile {
                NavigationLink {
                    AccountScreen()
                        .endsAboveAppTabBar()
                } label: {
                    SettingsHeaderCard(profile: me,
                                       pill: SettingsCopy.headerPill(isSignedIn: true,
                                                                     hasPhone: firebase.phoneNumber != nil))
                }
                .buttonStyle(.dsListRow)
            } else if !friends.profileLoaded {
                SettingsHeaderCard(title: "Your profile", subtitle: "Connecting…", accessory: .none)
            } else {
                Button {
                    router.selectedTab = .social
                } label: {
                    SettingsHeaderCard(title: "Choose a username", subtitle: "So friends can find you")
                }
                .buttonStyle(.dsListRow)
            }
            // Signed in with no profile card to open Account: phone, sign-in methods, sign
            // out and delete stay one tap away.
            if firebase.isSignedIn && friends.myProfile == nil {
                SettingsLinkRow("Account", icon: "person.crop.circle") {
                    AccountScreen()
                }
            }
        }
    }
}

/// The card's look: a large avatar, or a person glyph when there is no profile.
struct SettingsHeaderCard: View {
    private let title: String
    private let subtitle: String
    private let profile: FriendProfile?
    private let pill: String?
    private let accessory: DSListAccessory

    init(title: String, subtitle: String, accessory: DSListAccessory = .chevron) {
        self.title = title
        self.subtitle = subtitle
        self.profile = nil
        self.pill = nil
        self.accessory = accessory
    }

    init(profile: FriendProfile, pill: String?) {
        self.title = profile.name ?? "@\(profile.username)"
        self.subtitle = SettingsCopy.headerSubtitle(username: profile.username, hasName: profile.name != nil)
        self.profile = profile
        self.pill = pill
        self.accessory = .chevron
    }

    var body: some View {
        DSListRow(title, subtitle: Text(subtitle), titleWeight: .semibold, accessory: accessory, leading: {
            if let profile {
                DSAvatar(name: profile.name ?? profile.username, colorHex: profile.avatarColor,
                         photoURL: profile.photoURL, size: .large)
            } else {
                Image(systemName: "person.fill")
                    .dsText(.title)
                    .dynamicTypeSize(.large)
                    .foregroundStyle(DSColor.textSecondary)
                    .frame(width: DSSize.avatarLarge, height: DSSize.avatarLarge)
                    .background(DSColor.surfaceRaised, in: Circle())
                    .accessibilityHidden(true)
            }
        }, trailing: {
            if let pill {
                Text(pill)
                    .dsText(.footnote, weight: .semibold)
                    .foregroundStyle(DSColor.textPrimary)
                    .padding(.horizontal, DSSpacing.s)
                    .frame(minHeight: DSSize.pill)
                    .background(DSColor.surfaceRaised, in: Capsule())
            }
        })
        .padding(.vertical, DSSpacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Your night

/// What shapes the tracking of a night: the body the estimate uses, the drink-drive limit,
/// the Lock Screen's drinks, the coach, and two switches for the whole app.
private struct YourNightSection: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        let profile = appState.userProfile
        SettingsSection("Your night") {
            SettingsLinkRow("Your body", icon: "figure.stand", value: SettingsCopy.bodyDetail(profile)) {
                BodyScreen()
            }
            SettingsLinkRow("Drink-drive limit", icon: "car.fill", value: SettingsCopy.limitDetail(profile)) {
                DrinkDriveLimitScreen()
            }
            SettingsLinkRow("Lock Screen drinks", icon: "lock.iphone",
                            value: SettingsCopy.lockScreenDetail(chosen: profile.liveActivityDrinkIds.count)) {
                LockScreenDrinksScreen()
            }
            SettingsLinkRow("Coach & reports", icon: "sparkles",
                            value: SettingsCopy.aiDetail(enabled: profile.aiReportsEnabled)) {
                CoachScreen()
            }
            SettingsToggleRow("Calories", subtitle: "Off hides them everywhere in the app", icon: "flame.fill",
                              isOn: appState.settingBinding(\.showCalories))
            SettingsToggleRow("Haptics", subtitle: "Vibration as you log drinks and track your night",
                              icon: "iphone.radiowaves.left.and.right",
                              isOn: appState.settingBinding(\.hapticsEnabled))
        }
    }
}

// MARK: - Who sees what

private struct WhoSeesWhatSection: View {
    @EnvironmentObject private var friends: FriendsStore

    var body: some View {
        SettingsSection("Who sees what") {
            if friends.myProfile != nil {
                SettingsLinkRow("Friends", icon: "person.2.fill", value: "\(friends.friends.count)") {
                    FriendsListScreen()
                }
            }
            SettingsLinkRow("Privacy", icon: "eye.slash.fill") {
                WhoSeesWhatScreen()
            }
        }
    }
}
