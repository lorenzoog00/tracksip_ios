import SwiftUI
import Combine

/// The logo kept over the app at a cold launch, from the system launch screen (the same
/// logo on the same background, in the same place) until the screen under it shows real
/// content: not "Connecting…", not a "Choose a username" the next snapshot takes back,
/// not a feed still filling in. Never longer than `maxWait`, so offline or on a slow
/// network the app opens on what it has. RootView owns it.
nonisolated enum LaunchCover {
    /// The longest the logo stays.
    static let maxWait: Duration = .seconds(3)
    /// Still waiting after this long, a small spinner under the logo says it's working.
    static let spinnerDelay: Duration = .seconds(1)
    /// The logo fades out over this long.
    static let fade: Double = 0.3
}

/// When the launch logo may step aside.
nonisolated struct LaunchReadiness: Equatable {
    /// Firebase has said whether someone is signed in.
    var sessionKnown: Bool
    var signedIn: Bool
    var onboardingComplete: Bool
    /// Signed back in on a wiped phone: the cloud hasn't said yet whether this is a
    /// returning user.
    var restoringProfile: Bool
    /// Social (the launch tab) is on screen, so its first answer is what shows.
    var socialShowing: Bool
    /// My social profile's first snapshot has come in.
    var profileLoaded: Bool
    var hasUsername: Bool
    /// The feed has friends' photos to show, or knows there are none.
    var feedAnswered: Bool

    var isReady: Bool {
        guard sessionKnown else { return false }
        // Sign-in shows at once.
        guard signedIn else { return true }
        // Onboarding, once it's known this isn't a returning user.
        guard onboardingComplete else { return !restoringProfile }
        // Nights reads what's on the phone.
        guard socialShowing else { return true }
        guard profileLoaded else { return false }
        // Without a username, Social's first screen is the username form.
        return !hasUsername || feedAnswered
    }
}

/// Social's feed reports its first answer here for the launch logo: the feed belongs to
/// Social, out of RootView's sight.
final class LaunchFeedState: ObservableObject {
    static let shared = LaunchFeedState()

    @Published private(set) var friendPhotosLoaded = false

    func report(friendPhotosLoaded loaded: Bool) {
        if friendPhotosLoaded != loaded { friendPhotosLoaded = loaded }
    }
}

/// Holds the launch logo over RootView until `LaunchReadiness` says go, or `maxWait`.
/// Toasts draw in a window over the app, so it also keeps them off the logo and the
/// update wall.
struct LaunchCoverHost: ViewModifier {
    let updateRequired: Bool

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var firebase: FirebaseManager
    @EnvironmentObject private var friends: FriendsStore
    @ObservedObject private var feed = LaunchFeedState.shared
    @State private var shown = true
    @State private var spinnerShown = false

    private var readiness: LaunchReadiness {
        LaunchReadiness(
            sessionKnown: firebase.sessionKnown,
            signedIn: firebase.isSignedIn,
            onboardingComplete: appState.userProfile.onboardingComplete,
            restoringProfile: appState.isRestoringCloudProfile,
            socialShowing: appState.selectedTab == .social,
            profileLoaded: friends.profileLoaded,
            hasUsername: friends.myProfile != nil,
            feedAnswered: feed.friendPhotosLoaded
        )
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if shown {
                    LaunchCoverView(showsSpinner: spinnerShown)
                        .transition(.opacity)
                }
            }
            .task { await hold() }
            .onChange(of: readiness.isReady, initial: true) { _, ready in
                if ready { end() }
            }
            .onChange(of: updateRequired || shown, initial: true) { _, walled in
                ToastCenter.shared.setWalled(walled)
            }
    }

    /// The logo's clock: a spinner under it after `spinnerDelay`, and gone by `maxWait`
    /// whatever has loaded.
    private func hold() async {
        try? await Task.sleep(for: LaunchCover.spinnerDelay)
        guard !Task.isCancelled, shown else { return }
        withAnimation(.easeIn(duration: 0.2)) { spinnerShown = true }
        try? await Task.sleep(for: LaunchCover.maxWait - LaunchCover.spinnerDelay)
        guard !Task.isCancelled else { return }
        end()
    }

    private func end() {
        guard shown else { return }
        withAnimation(.easeOut(duration: LaunchCover.fade)) { shown = false }
    }
}

/// The launch screen, drawn by the app: `LaunchBackground` with `LaunchLogo` at its own
/// size, centred on the whole screen as the system draws it (Info.plist `UILaunchScreen`),
/// so the hand-over can't be seen.
struct LaunchCoverView: View {
    let showsSpinner: Bool

    var body: some View {
        ZStack {
            Color("LaunchBackground")
            Image("LaunchLogo")
            if showsSpinner {
                // Under the 120-pt logo, which stays centred.
                ProgressView()
                    .tint(AppColors.textSecondary)
                    .offset(y: 100)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tracksip")
        .accessibilityValue(showsSpinner ? Text("Loading") : Text(""))
        .accessibilityAddTraits(.isModal)
    }
}
