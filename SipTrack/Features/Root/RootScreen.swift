import SwiftUI

/// The full-screen state RootView shows. Pure, so the order of the checks is tested.
nonisolated enum RootScreen: Equatable {
    case loadingLocalData, welcome, restoringProfile, onboarding, tabs

    /// `welcomeDismissed`: "Not now" on the welcome (`SessionStore.shouldShowAuth` false).
    static func pick(localDataReady: Bool, sessionKnown: Bool, signedIn: Bool, welcomeDismissed: Bool,
                     onboardingComplete: Bool, restoringProfile: Bool) -> RootScreen {
        // Started before the phone's first unlock after a restart: the profile on the
        // phone is unread, so "has this account been set up?" has no answer yet.
        // Deciding anyway is what asked people for their weight again after a dead
        // battery.
        guard localDataReady else { return .loadingLocalData }
        // Firebase hasn't said yet whether anyone is signed in: not "signed out" yet.
        guard sessionKnown else { return .loadingLocalData }
        // Signed out: the welcome (Apple, Google or email) at every cold start and after
        // a sign-out, until "Not now" leaves the tabs' signed-out screens for this run.
        // Never the tabs straight away: Social had nothing to connect to and said
        // "Connecting…" for good.
        guard signedIn else { return welcomeDismissed ? .tabs : .welcome }
        // Signing out wipes the local profile, so the instant someone signs back in
        // a returning user is indistinguishable from a new one. Wait for the cloud
        // to say which, instead of asking a long-standing customer for their weight
        // again, and worse, overwriting the real measurements when they answer.
        guard onboardingComplete else { return restoringProfile ? .restoringProfile : .onboarding }
        return .tabs
    }
}

/// When the tracking prompt may show: over the tabs only, once the launch logo has gone.
/// Never over the welcome, sign-up or the update wall, so a new account meets it when
/// sign-up finishes. Pure, so it is tested.
nonisolated enum ConsentTiming {
    static func mayPrompt(screen: RootScreen, updateRequired: Bool, covered: Bool) -> Bool {
        screen == .tabs && !updateRequired && !covered
    }

    /// Passes `may` on, a yes only once the first screen has been seen for a second. Cancelled
    /// by then, it says nothing: whatever replaced it has the answer.
    @MainActor
    static func pass(_ may: Bool, on clock: any Clock<Duration>, to allowPrompt: (Bool) async -> Void) async {
        if may { try? await clock.sleep(for: .seconds(1)) }
        if !Task.isCancelled { await allowPrompt(may) }
    }
}

/// What the root sets off beyond its stores: the app's notices, toasts and prompts, and
/// UIKit's state. Built by `AppContainer` on the app's singletons; nothing in a test.
struct RootEffects {
    /// A notice is on screen (`NoticeCenter`).
    var noticeShowing: () -> Bool = { false }
    /// Every toast goes: a "Posted" toast's Undo belongs to the account that posted.
    var dismissToasts: () -> Void = {}
    /// The launch logo or the update wall covers the app: no toast draws over them.
    var wallToasts: (Bool) -> Void = { _ in }
    /// The tracking prompt may show (`ConsentTiming`).
    var allowTrackingPrompt: (Bool) async -> Void = { _ in }
    /// "Notify me" on What's new: notifications, then the app's news.
    var turnOnAppNews: () async -> Void = {}
    /// Read live from UIKit, unlike `scenePhase` inside a running task.
    var appIsActive: () -> Bool = { true }
    /// Puts the keyboard away.
    var endEditing: () -> Void = {}
}

/// Shown for the second or two between signing in and the cloud profile
/// landing. Deliberately says nothing about setting anything up: for the
/// returning user this is the common case, and it is about to disappear.
struct RestoringProfileView: View {
    var body: some View {
        VStack(spacing: DSSpacing.m) {
            ProgressView()
                .tint(DSColor.accent)
                .scaleEffect(1.2)
            Text("Getting your account")
                .dsText(.body, color: DSColor.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DSColor.background.ignoresSafeArea())
    }
}

/// Covers the whole app when this version is below `RequiredUpdate`'s
/// minimum. No close button: the only way out is the App Store.
struct UpdateRequiredView: View {
    var body: some View {
        DSEmptyState(systemImage: "arrow.down.app.fill", title: String(localized: "Update required"),
                     message: String(localized: "This version of Tracksip is no longer supported. Update to keep tracking your nights.")) {
            Link("Update on the App Store", destination: AppStoreUpdate.productURL)
                .buttonStyle(.dsPrimary)
        }
        .frame(maxHeight: .infinity)
        .background(DSColor.background.ignoresSafeArea())
    }
}

/// Opens `TrackingPermission`'s prompt when `ConsentTiming` allows, and closes it again
/// when the tabs go (a sign-out). A modifier of its own so RootView isn't rebuilt whenever
/// the launch feed state changes.
struct ConsentPromptHost: ViewModifier {
    let screen: RootScreen
    let updateRequired: Bool
    let allowPrompt: (Bool) async -> Void

    @EnvironmentObject private var launch: LaunchFeedState
    @Environment(\.clock) private var clock

    func body(content: Content) -> some View {
        let may = ConsentTiming.mayPrompt(screen: screen, updateRequired: updateRequired, covered: launch.isCovered)
        content.task(id: may) { await ConsentTiming.pass(may, on: clock, to: allowPrompt) }
    }
}

/// Opens the App Store for a tapped update announcement. Waits for the app to be active:
/// the tap can arrive before a cold launch or an unlock finishes, when opening a link
/// may do nothing.
struct AppStoreTapHost: ViewModifier {
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.onChange(of: router.pendingAppStore && scenePhase == .active, initial: true) { _, ready in
            guard ready else { return }
            router.pendingAppStore = false
            openURL(AppStoreUpdate.productURL)
        }
    }
}

/// Calls `action` each time the notice on screen goes away, in the view update after
/// it, so the dismissed notice's own handler has already run. A modifier of its own so
/// RootView's body isn't rebuilt for every notice.
struct OnNoticeCleared: ViewModifier {
    let action: () -> Void

    @EnvironmentObject private var notices: NoticeCenter

    func body(content: Content) -> some View {
        content.onChange(of: notices.current?.id) { _, id in
            if id == nil { action() }
        }
    }
}
