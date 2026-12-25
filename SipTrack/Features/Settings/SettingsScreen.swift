import SwiftUI

// MARK: - Settings

/// Everything the user can change, in one place: the Settings tab's root, also opened by
/// the Nights header and `Route.profile`. The profile card opens Account; then what tracks
/// a night, who sees what, notifications, the permissions iOS holds, and help. Each row
/// opens its own page, and every switch saves as it flips: there is no Save button.
struct SettingsView: View {
    @EnvironmentObject private var firebase: FirebaseManager
    @EnvironmentObject private var friends: FriendsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The Settings tab's stack has no `Route` table of its own, so Settings brings one as
    /// its root: Getting Started and its "Show me" links are `Route`s. The night routes in
    /// it open on Nights (`RouteHost`).
    var registersRoutes = false

    var body: some View {
        SettingsScrollPage(String(localized: "Settings"), largeTitle: true) {
            SettingsHeader()
            YourNightSection()
            WhoSeesWhatSection()
            SettingsSection {
                SettingsLinkRow(String(localized: "Notifications"), icon: "bell.fill") {
                    NotificationsScreen()
                }
                SettingsLinkRow(String(localized: "Permissions"), icon: "checkmark.shield.fill") {
                    PermissionsScreen()
                }
                SettingsLinkRow(String(localized: "Help"), icon: "questionmark.circle.fill") {
                    HelpScreen()
                }
            }
        }
        // The profile card settles into its loaded shape, and the page under it follows.
        .animation(reduceMotion ? DSMotion.fade : DSMotion.travel,
                   value: [friends.profileLoaded, friends.myProfile == nil, firebase.phoneNumber == nil])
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
                link(SettingsHeaderCard(title: String(localized: "Sign in"), subtitle: String(localized: "To post photos and see friends"))) {
                    AuthView(startOnSignUp: false)
                }
            } else if let me = friends.myProfile {
                link(SettingsHeaderCard(profile: me, pill: SettingsCopy.headerPill(
                    isSignedIn: true, hasPhone: firebase.phoneNumber != nil))) {
                    AccountScreen()
                }
            } else if !friends.profileLoaded {
                SettingsHeaderCard(title: String(localized: "Your profile"), subtitle: String(localized: "Connecting…"), accessory: .none)
            } else {
                Button {
                    router.selectedTab = .social
                } label: {
                    SettingsHeaderCard(title: String(localized: "Choose a username"), subtitle: String(localized: "So friends can find you"))
                }
                .buttonStyle(.dsListRow)
            }
            // Signed in with no profile card to open Account: phone, sign-in methods, sign
            // out and delete stay one tap away.
            if firebase.isSignedIn && friends.myProfile == nil {
                SettingsLinkRow(String(localized: "Account"), icon: "person.crop.circle") {
                    AccountScreen()
                }
            }
        }
    }

    private func link(_ card: SettingsHeaderCard, @ViewBuilder to destination: () -> some View) -> some View {
        NavigationLink {
            destination()
                .endsAboveAppTabBar()
        } label: {
            card
        }
        .buttonStyle(.dsListRow)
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
                SettingsPill(pill)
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
    @Environment(ProfileStore.self) private var profileStore

    var body: some View {
        let profile = profileStore.userProfile
        SettingsSection(String(localized: "Your night")) {
            SettingsLinkRow(String(localized: "Your body"), icon: "figure.stand", value: SettingsCopy.bodyDetail(profile)) {
                BodyScreen()
            }
            SettingsLinkRow(String(localized: "Drink-drive limit"), icon: "car.fill", value: SettingsCopy.limitDetail(profile)) {
                DrinkDriveLimitScreen()
            }
            SettingsLinkRow(String(localized: "Lock Screen drinks"), icon: "lock.iphone",
                            value: SettingsCopy.lockScreenDetail(chosen: profile.liveActivityDrinkIds.count)) {
                LockScreenDrinksScreen()
            }
            SettingsLinkRow(String(localized: "Coach & reports"), icon: "sparkles",
                            value: SettingsCopy.aiDetail(enabled: profile.aiReportsEnabled)) {
                CoachScreen()
            }
            DSToggleRow(String(localized: "Calories"), subtitle: String(localized: "Off hides them everywhere in the app"), icon: "flame.fill",
                              isOn: profileStore.binding(\.showCalories))
            DSToggleRow(String(localized: "Haptics"), subtitle: String(localized: "Vibration as you log drinks and track your night"),
                              icon: "iphone.radiowaves.left.and.right",
                              isOn: profileStore.binding(\.hapticsEnabled))
        }
    }
}

// MARK: - Who sees what

private struct WhoSeesWhatSection: View {
    @EnvironmentObject private var friends: FriendsStore

    var body: some View {
        SettingsSection(String(localized: "Who sees what")) {
            if friends.myProfile != nil {
                SettingsLinkRow(String(localized: "Friends"), icon: "person.2.fill", value: "\(friends.friends.count)") {
                    FriendsListScreen()
                }
            }
            SettingsLinkRow(String(localized: "Privacy"), icon: "eye.slash.fill") {
                WhoSeesWhatScreen()
            }
        }
    }
}
