import Combine
import SwiftUI

/// The logo kept over the app at a cold launch, from the system launch screen (the same
/// logo on the same background, in the same place) until the screen under it shows real
/// content: not "Connecting…", not a "Choose a username" the next snapshot takes back,
/// not a feed still filling in. Firestore answers from the phone's cache first, so with
/// anything cached that's a moment. Never longer than `maxWait`: on a slow bar connection
/// the app opens on what it has rather than waiting for the network. RootView owns it.
nonisolated enum LaunchCover {
    /// The longest the logo stays.
    static let maxWait: Duration = .seconds(2)
    /// The logo fades out over this long.
    static let fade: Double = 0.3
}

/// When the launch logo may step aside.
nonisolated struct LaunchReadiness: Equatable {
    /// The phone's files are read (`AppLifecycle.localDataReady`). False only when iOS
    /// started the app before the first unlock after a restart.
    var localDataReady: Bool = true
    /// Firebase has said whether someone is signed in.
    var sessionKnown: Bool
    var signedIn: Bool
    var onboardingComplete: Bool
    /// Signed back in on a wiped phone: the cloud hasn't said yet whether this is a
    /// returning user.
    var restoringProfile: Bool
    /// Social (the launch tab) is on screen, so its first answer is what shows.
    var socialShowing: Bool
    /// A tapped morning check-in opens over the tabs: nobody waits for the feed under it.
    var checkInPending: Bool = false
    /// My social profile's first snapshot has come in.
    var profileLoaded: Bool
    /// The profile listener failed, or no answer came in time: Social says "Couldn't
    /// connect" with Try again, which is real content.
    var profileFailed: Bool = false
    var hasUsername: Bool
    /// The feed has friends' photos to show, or knows there are none.
    var feedAnswered: Bool

    var isReady: Bool {
        // Nothing on screen is right until the profile and nights are read.
        guard localDataReady else { return false }
        guard sessionKnown else { return false }
        // The welcome shows at once.
        guard signedIn else { return true }
        // Onboarding, once it's known this isn't a returning user.
        guard onboardingComplete else { return !restoringProfile }
        // Nights reads what's on the phone.
        guard socialShowing, !checkInPending else { return true }
        guard profileLoaded else { return profileFailed }
        // Without a username, Social's first screen is the username form.
        return !hasUsername || feedAnswered
    }
}

/// Social's feed reports its first answer here for the launch logo: the feed belongs to
/// Social, out of RootView's sight. The logo in turn reports when it has gone, for what
/// plays over the app (`NightOverHost`). One for the app, made by `AppContainer`.
final class LaunchFeedState: ObservableObject {
    @Published private(set) var friendPhotosLoaded = false
    /// The launch logo or the update wall covers the app.
    @Published private(set) var isCovered = true

    func report(isCovered covered: Bool) {
        if isCovered != covered { isCovered = covered }
    }

    func report(friendPhotosLoaded loaded: Bool) {
        if friendPhotosLoaded != loaded { friendPhotosLoaded = loaded }
    }
}

/// Holds the launch logo over RootView until `LaunchReadiness` says go, or `maxWait`.
/// Toasts draw in a window over the app, so it also keeps them off the logo and the
/// update wall.
struct LaunchCoverHost: ViewModifier {
    let updateRequired: Bool
    /// Keeps toasts off the logo and the wall (`RootEffects.wallToasts`).
    let wallToasts: (Bool) -> Void

    @Environment(AppLifecycle.self) private var app
    @Environment(SessionStore.self) private var session
    @Environment(ProfileStore.self) private var profileStore
    @Environment(Router.self) private var router
    @EnvironmentObject private var firebase: FirebaseManager
    @EnvironmentObject private var friends: FriendsStore
    @EnvironmentObject private var feed: LaunchFeedState
    @Environment(\.clock) private var clock
    @State private var shown = true
    /// Until the logo has faded out, not only started to: what plays over the app waits.
    @State private var covering = true

    private var readiness: LaunchReadiness {
        LaunchReadiness(
            localDataReady: app.localDataReady,
            sessionKnown: firebase.sessionKnown,
            signedIn: firebase.isSignedIn,
            onboardingComplete: profileStore.userProfile.onboardingComplete,
            restoringProfile: session.isRestoringCloudProfile,
            socialShowing: router.selectedTab == .social,
            checkInPending: router.pendingCheckIn != nil,
            profileLoaded: friends.profileLoaded,
            profileFailed: friends.profileFailed,
            hasUsername: friends.myProfile != nil,
            feedAnswered: feed.friendPhotosLoaded
        )
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if shown {
                    LaunchCoverView()
                        .transition(.opacity)
                }
            }
            .task { await hold() }
            .onChange(of: readiness.isReady, initial: true) { _, ready in
                if ready { end() }
            }
            .onChange(of: updateRequired || covering, initial: true) { _, walled in
                wallToasts(walled)
                feed.report(isCovered: walled)
            }
    }

    /// Gone by `maxWait` whatever has loaded.
    private func hold() async {
        try? await clock.sleep(for: LaunchCover.maxWait)
        guard !Task.isCancelled else { return }
        end()
    }

    private func end() {
        guard shown else { return }
        withAnimation(.easeOut(duration: LaunchCover.fade)) { shown = false } completion: { covering = false }
    }
}

/// The launch screen, drawn by the app: `LaunchBackground` with `LaunchLogo` at its own
/// size, centred on the whole screen as the system draws it (Info.plist `UILaunchScreen`),
/// so the hand-over can't be seen.
struct LaunchCoverView: View {
    var body: some View {
        ZStack {
            Color("LaunchBackground")
            Image("LaunchLogo")
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tracksip")
        .accessibilityAddTraits(.isModal)
    }
}
