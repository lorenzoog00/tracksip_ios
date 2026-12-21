import Combine
import SwiftUI

/// Shown for the second or two between signing in and the cloud profile
/// landing. Deliberately says nothing about setting anything up: for the
/// returning user this is the common case, and it is about to disappear.
struct RestoringProfileView: View {
    var body: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            VStack(spacing: 16) {
                ProgressView()
                    .tint(AppColors.accent)
                    .scaleEffect(1.2)
                Text("Getting your account")
                    .font(.system(size: 17))
                    .foregroundStyle(AppColors.textSecondary)
            }
        }
    }
}

/// The screen for each `Route`. Registered at the root of the Nights stack, and by the
/// Search and Settings tabs' roots, whose stacks have no table of their own. There `host`
/// is `.social`, and the night routes never get here (`RouteHost.pushes`).
struct RouteDestinationView: View {
    @EnvironmentObject var appState: AppState
    let route: Route
    var host: RouteHost = .nights

    var body: some View {
        Group {
            switch route {
            case .event(let id):
                ActiveEventView(eventId: id)
            case .guidedEvent(let id, let target):
                ActiveEventView(eventId: id, guideTarget: target)
            case .summary(let id):
                SummaryView(eventId: id)
            case .stories(let id):
                StoriesView(eventId: id)
            case .calendar:
                CalendarScreen()
            case .dashboard:
                StatsScreen()
            case .challenges:
                ChallengesView()
            case .drinks:
                DrinksView()
            case .guidedDrinkCalories:
                DrinksView(highlightsCalories: true)
            case .profile:
                SettingsView()
            case .guidedProfile(let target):
                SettingsPageView(page: target.settingsPage, guideTarget: target)
            case .settings(let page):
                SettingsPageView(page: page)
            case .gettingStarted:
                if let userID = appState.currentUserId {
                    GettingStartedView(userID: userID, host: host)
                        .id(userID)
                }
            case .auth(let signUp):
                AuthView(startOnSignUp: signUp)
            case .coach:
                CoachView()
            }
        }
        .endsAboveAppTabBar()
    }
}

/// The tabs of the bottom bar (`AppTabBar`).
nonisolated enum AppTab: Hashable {
    /// The Nights screen (the old Home); the case name stays `home`.
    case home, social, search, settings
}

extension AppTab {
    /// The screen the app opens on, and returns to after a sign-out.
    static let launch: AppTab = .social
}

/// The full-screen state RootView shows. Pure, so the order of the checks is tested.
nonisolated enum RootScreen: Equatable {
    case loadingLocalData, welcome, restoringProfile, onboarding, tabs

    /// `welcomeDismissed`: "Not now" on the welcome (`AppState.shouldShowAuth` false).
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
}

/// Opens `TrackingPermission`'s prompt when `ConsentTiming` allows, and closes it again
/// when the tabs go (a sign-out). A modifier of its own so RootView isn't rebuilt
/// whenever the launch feed state changes.
private struct ConsentPromptHost: ViewModifier {
    let screen: RootScreen
    let updateRequired: Bool

    @ObservedObject private var launch = LaunchFeedState.shared

    func body(content: Content) -> some View {
        content.onChange(of: ConsentTiming.mayPrompt(screen: screen, updateRequired: updateRequired,
                                                     covered: launch.isCovered),
                         initial: true) { _, may in
            Task { await TrackingPermission.shared.setPromptsAllowed(may) }
        }
    }
}

/// Covers the whole app when this version is below `RequiredUpdate`'s
/// minimum. No close button: the only way out is the App Store.
struct UpdateRequiredView: View {
    var body: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "arrow.down.app.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(AppColors.accent)
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("Update required")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(AppColors.text)
                    Text("This version of Tracksip is no longer supported. Update to keep tracking your nights.")
                        .font(.system(size: 17))
                        .foregroundStyle(AppColors.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 32)
                Link(destination: AppStoreUpdate.productURL) {
                    Text("Update on the App Store")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(AppColors.accent)
                        .cornerRadius(14)
                }
                .padding(.horizontal, 24)
            }
        }
    }
}

/// Opens the App Store for a tapped update announcement. Waits for the app to be active:
/// the tap can arrive before a cold launch or an unlock finishes, when opening a link
/// may do nothing.
private struct AppStoreTapHost: ViewModifier {
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.onChange(of: router.pendingAppStore && scenePhase == .active, initial: true) { _, ready in
            guard ready else { return }
            router.pendingAppStore = false
            UIApplication.shared.open(AppStoreUpdate.productURL)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var appState: AppState
    @Environment(Router.self) private var router
    @EnvironmentObject var firebase: FirebaseManager
    @EnvironmentObject var countryDetector: LocationCountryDetector
    @EnvironmentObject var friends: FriendsStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var path = NavigationPath()
    @State private var updateRequired = false
    /// A lock-screen camera tap waiting for the app to finish coming to the front.
    @State private var pendingCamera: CameraRequest?

    private var screen: RootScreen {
        RootScreen.pick(
            localDataReady: appState.localDataReady,
            sessionKnown: firebase.sessionKnown,
            signedIn: firebase.isSignedIn,
            welcomeDismissed: !appState.shouldShowAuth,
            onboardingComplete: appState.userProfile.onboardingComplete,
            restoringProfile: appState.isRestoringCloudProfile
        )
    }

    /// True when the tabs are on screen, not the welcome, onboarding or the
    /// update-required wall.
    private var showsTabs: Bool {
        screen == .tabs && !updateRequired
    }

    /// The lock-screen camera button. The request moves to `pendingCamera` and is
    /// served by presentPendingCamera, which waits for the app to be ready instead of
    /// dropping it.
    ///
    /// The camera is presented from here, not by the night screen. It used to push a
    /// fresh night screen that opened its own camera, and when that night screen was
    /// already on top SwiftUI kept the existing one, so the camera never opened.
    private func handleCameraRequest() {
        guard let request = router.cameraRequest else { return }
        router.cameraRequest = nil
        pendingCamera = request
    }

    /// Opens the camera for a lock-screen tap. Every early version of this lost the
    /// tap somewhere, so each step now waits rather than gives up:
    ///  - A cold launch (iOS often kills the app while the phone is locked) starts
    ///    signed out for a moment, and that flip resets the navigation stack; wait
    ///    until sign-in has settled and the tabs are on screen.
    ///  - The tap arrives before unlock finishes; wait for the scene to be active.
    ///  - A presentation refused mid-transition fails silently; check the camera is
    ///    really in a window afterwards, and try again if not.
    /// Any running night will do: the card's id can trail the app's after a sync.
    private func presentPendingCamera() async {
        guard let request = pendingCamera else { return }
        // Cleared only at the end: changing pendingCamera restarts this task, which
        // would cancel the sleeps below and spend every retry at once.
        defer { if pendingCamera?.id == request.id { pendingCamera = nil } }

        // Up to 30 s for the app to be ready: the tap lands on the Lock Screen, and
        // Face ID or the passcode comes before the app is active.
        //
        // Not `scenePhase`: this task holds the copy of the view it started with, and
        // an @Environment value in that copy never changes. A tap that arrived while
        // the app was in the background saw "background" for the whole wait, gave up,
        // and only a second tap (app already active) opened the camera.
        for _ in 0..<150 {
            if Task.isCancelled { return }
            if Self.appIsActive, showsTabs, firebase.isSignedIn,
               !appState.isRestoringCloudProfile { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard !Task.isCancelled, Self.appIsActive, showsTabs else { return }

        guard let night = appState.activeEvent else {
            NoticeCenter.shared.show(Notice(
                icon: "moon.zzz.fill",
                title: "This night has ended",
                message: "Photos can only be added while the night is running.",
                actions: [NoticeAction("OK")]
            ))
            return
        }

        // A night camera is already up (the hub's or the night screen's): that one serves,
        // and the screen under it stays where it is.
        if LockScreenCamera.isShowing { return }

        // The night screen underneath, so closing the camera lands there.
        router.selectedTab = .home
        var nightOnly = NavigationPath()
        nightOnly.append(Route.event(night.id))
        if path != nightOnly { path = nightOnly }
        try? await Task.sleep(for: .milliseconds(450))

        // Up to about 6 s of attempts.
        for _ in 0..<12 {
            if Task.isCancelled || LockScreenCamera.isShowing { return }
            let presented = LockScreenCamera.present(event: night, appState: appState)
            try? await Task.sleep(for: .milliseconds(presented ? 700 : 300))
        }
    }

    /// The "Heads up" after a drink (stage change, pace, driving limit). Shown here, the
    /// one view that is always alive, so it appears once wherever the drink was added:
    /// the night screen, the Social hub, the lock screen or the watch.
    private func presentDrinkWarnings(count: Int) {
        guard count > 0 else { return }
        NoticeCenter.shared.show(Notice(
            icon: "exclamationmark.triangle.fill",
            tone: .danger,
            title: "Heads up",
            message: appState.activeWarnings.map(\.message).joined(separator: "\n\n"),
            actions: [NoticeAction("Got it") {
                appState.dismissWarnings()
                // The same drink's water nudge waited behind this.
                presentWaterNudge(appState.showWaterNudge)
            }]
        ))
    }

    /// The water nudge after a drink, from here for the same reason. Never over a pending
    /// "Heads up": one notice shows at a time, and the nudge would replace the warning,
    /// which then stays undismissed. "Got it" brings the nudge instead.
    private func presentWaterNudge(_ nudging: Bool) {
        guard nudging, WarningQueue.shouldShowWaterNudge(activeWarnings: appState.activeWarnings) else { return }
        NoticeCenter.shared.show(Notice(
            icon: "drop.fill",
            tone: .water,
            title: "Water break",
            message: "You're falling behind on water. A glass now paces the rest of the night.",
            actions: [
                NoticeAction("Add a glass") {
                    if let eventId = appState.activeEvent?.id {
                        appState.addWater(eventId: eventId)
                    }
                    appState.dismissWaterNudge()
                },
                NoticeAction("Not now", kind: .quiet) { appState.dismissWaterNudge() }
            ]
        ))
    }

    /// The nudge is still owed (neither of its buttons pressed) but nothing is on screen:
    /// a warning held it back, or another notice replaced it and has gone. Never over a
    /// pending "Heads up" or any other notice.
    private func representWaterNudgeIfNeeded() {
        guard WarningQueue.shouldRepresentWaterNudge(
            showWaterNudge: appState.showWaterNudge,
            activeWarnings: appState.activeWarnings,
            noticeShowing: NoticeCenter.shared.current != nil
        ) else { return }
        presentWaterNudge(true)
    }

    /// The notice on screen has gone. A "Heads up" only leaves through "Got it", which
    /// clears the warnings, so warnings still pending here mean another notice pushed it
    /// off: it comes back first. Otherwise a nudge still owed.
    private func noticeCleared() {
        presentDrinkWarnings(count: appState.activeWarnings.count)
        representWaterNudgeIfNeeded()
    }

    /// Read live from UIKit, unlike `scenePhase` inside a running task.
    /// What's new, once per update, and only over a quiet screen: anything the user
    /// tapped to get here comes first, and it waits for the next launch instead.
    private func presentWhatsNew() async {
        guard WhatsNew.isUnseen else { return }
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled, showsTabs, firebase.isSignedIn,
              NoticeCenter.shared.current == nil, appState.activeEvent == nil, appState.nightEnding == nil,
              router.pendingCheckIn == nil, router.pendingFriendLink == nil,
              router.pendingActivity == nil, pendingCamera == nil else { return }
        NoticeCenter.shared.show(Notice(
            icon: "sparkles",
            title: WhatsNew.title,
            message: WhatsNew.message,
            actions: [
                NoticeAction("Notify me") {
                    WhatsNew.markSeen()
                    Task {
                        if await WaterReminderManager.shared.requestPermissionIfNeeded() {
                            await PushRegistration.registerIfAuthorized()
                        }
                        try? await FirebaseManager.shared.setNotificationPref("app_news", on: true)
                    }
                },
                NoticeAction("Not now", kind: .quiet) { WhatsNew.markSeen() }
            ]
        ))
    }

    /// Coach for accounts from before it came on by default, asked once (`CoachIntro`).
    /// After What's new, and only over a quiet screen; up to a minute for the cloud
    /// profile and that screen, else at the next launch.
    private func presentCoachIntro() async {
        guard firebase.isSignedIn else { return }
        try? await Task.sleep(for: .seconds(4))
        for _ in 0..<60 {
            guard !Task.isCancelled, firebase.isSignedIn, let uid = appState.currentUserId else { return }
            let profile = appState.userProfile
            if profile.aiReportsEnabled == true || CoachIntro.isAnswered(uid: uid) { return }
            let quiet = showsTabs && NoticeCenter.shared.current == nil && appState.nightEnding == nil
                && router.pendingCheckIn == nil && router.pendingFriendLink == nil
                && router.pendingActivity == nil && pendingCamera == nil
            if quiet, CoachIntro.shouldAsk(coachOn: false, onboardingComplete: profile.onboardingComplete,
                                           cloudMerged: appState.hasAppliedCloudData, answered: false) {
                NoticeCenter.shared.show(Notice(
                    icon: "sparkles",
                    title: CoachIntro.title,
                    message: CoachIntro.message,
                    actions: [
                        NoticeAction("Turn on Coach") {
                            CoachIntro.markAnswered(uid: uid)
                            appState.setAIReportsEnabled(true)
                        },
                        NoticeAction("Not now", kind: .quiet) { CoachIntro.markAnswered(uid: uid) }
                    ]
                ))
                return
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private static var appIsActive: Bool {
        UIApplication.shared.applicationState == .active
    }

    /// A friend link. Kept on the phone while it can't show (signed out, onboarding, the
    /// update wall) and brought back by `resumeHeldFriendLink`; otherwise left set for
    /// SocialRootView to present and clear.
    private func handleFriendLink() {
        guard let name = router.pendingFriendLink else { return }
        switch pendingLinkGate {
        case .wait: return
        case .hold:
            // A tapped push belongs to the account it was sent to: never kept for the next.
            if !router.friendLinkFromPush { HeldFriendLink().hold(name) }
            router.pendingFriendLink = nil
        case .showSocial:
            HeldFriendLink().clear()
            router.selectedTab = .social
        }
    }

    /// A held friend link, once someone is signed in on the tabs: the invite of whoever
    /// sent the link waits through sign-up and onboarding, and a relaunch.
    private func resumeHeldFriendLink() {
        guard pendingLinkGate == .showSocial, router.pendingFriendLink == nil,
              let name = HeldFriendLink().take() else { return }
        router.pendingFriendLink = name
    }

    /// On a cold launch (a tapped push or link) the stored session is restored a moment
    /// after the first frame: the link waits for it rather than being dropped, and the
    /// sign-in change below asks again.
    private var pendingLinkGate: PendingLinkGate {
        PendingLinkGate.decide(signedIn: firebase.isSignedIn,
                               sessionStored: appState.currentUserId != nil,
                               tabsShowing: showsTabs)
    }

    /// A tapped activity push (a photo, a friend request or an acceptance). Same rules as a
    /// friend link, but it belongs to an account and is never held: wait for a cold-launch
    /// session restore, drop it when the tabs are not showing, otherwise switch to Social,
    /// whose feed opens it and clears this.
    private func handlePendingActivity() {
        guard router.pendingActivity != nil else { return }
        switch pendingLinkGate {
        case .wait: return
        case .hold: router.pendingActivity = nil
        case .showSocial: router.selectedTab = .social
        }
    }

    var body: some View {
        // The check-in sheet's binding reads this in its getter, which runs outside `body`,
        // and the Router redraws a view only for what its `body` read. Read here, a
        // check-in that arrives redraws this view and the sheet opens.
        let _ = router.pendingCheckIn
        Group {
            switch screen {
            case .loadingLocalData, .restoringProfile:
                RestoringProfileView()
            case .welcome:
                WelcomeView()
            case .onboarding:
                OnboardingView()
            case .tabs:
                // The four tabs over the bottom bar, each alive with its own stack so
                // switching keeps each one's place (`AppTabsView`).
                AppTabsView(path: $path)
                // The morning check-in (a tapped morning notification, the Home
                // card or the summary's "Check in"). The binding is read on
                // every render rather than watched with onChange, so a cold
                // launch from the notification, which sets `pendingCheckIn`
                // before this view exists, still presents it once the stored
                // session is restored. It never covers the update wall.
                .sheet(item: Binding<PendingCheckIn?>(
                    get: {
                        guard firebase.isSignedIn, !updateRequired else { return nil }
                        return router.pendingCheckIn
                    },
                    set: { router.pendingCheckIn = $0 }
                )) { pending in
                    MorningCheckInSheet(pending: pending,
                                        opensOnPlan: appState.reports.morningPlans[pending.eventId] != nil)
                }
            }
        }
        .preferredColorScheme(.dark)
        // "Night over", over the tabs and their bars. Under the notices: a warning covers it.
        .modifier(NightOverHost(path: $path, isReady: showsTabs))
        .modifier(AppStoreTapHost())
        // Toasts ("Posted" with Undo) at the bottom, in a window of their own over the app,
        // so one shows over any sheet or cover. None draws while a notice (a safety warning
        // above all) or the update wall is up, so those always cover a toast.
        .toastHost()
        // Hosted here, outside the navigation stack, so a notice covers the
        // navigation bar rather than leaving it stranded above the backdrop. The
        // fallback host: it draws whenever no sheet with a host of its own is up.
        .rootNoticeHost()
        // Above the notice host so nothing can sit on top of it. Re-checked
        // on every return to the foreground, so raising the minimum in
        // Firestore reaches people who leave the app open in the background.
        .overlay {
            if updateRequired { UpdateRequiredView() }
        }
        // Over everything, the wall included: the launch screen until there's content.
        // It also keeps toasts, which draw in a window over this one, off the wall.
        .modifier(LaunchCoverHost(updateRequired: updateRequired))
        // The tracking prompt waits for the tabs.
        .modifier(ConsentPromptHost(screen: screen, updateRequired: updateRequired))
        .task(id: firebase.isSignedIn) { await presentWhatsNew() }
        .task(id: firebase.isSignedIn) { await presentCoachIntro() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            let required = await RequiredUpdate.check()
            guard !Task.isCancelled else { return }
            updateRequired = required
        }
        .onChange(of: router.cameraRequest) { _, _ in handleCameraRequest() }
        .task(id: pendingCamera?.id) { await presentPendingCamera() }
        // Night photos saved where their night's listing doesn't look go to that night,
        // once a launch, after the phone's files are read.
        .task(id: appState.localDataReady) {
            guard appState.localDataReady else { return }
            await NightPhotoRecovery.adoptOnce(appState: appState)
        }
        .onAppear {
            handleCameraRequest()
            handleFriendLink()
            handlePendingActivity()
            // A warning or nudge raised before this view existed (a watch or lock-screen
            // drink during launch) would otherwise wait for the next drink.
            presentDrinkWarnings(count: appState.activeWarnings.count)
            representWaterNudgeIfNeeded()
        }
        .onChange(of: router.pendingFriendLink) { _, _ in handleFriendLink() }
        .onChange(of: router.pendingActivity) { _, _ in handlePendingActivity() }
        .onChange(of: showsTabs) { _, showing in
            if !showing {
                handleFriendLink()
                router.pendingActivity = nil
            }
        }
        // Each change of sign-in, onboarding or the tabs: a held friend link comes back.
        // A link waiting for the session is kept if the gate turns to holding it.
        .onChange(of: pendingLinkGate, initial: true) { _, _ in
            handleFriendLink()
            handlePendingActivity()
            resumeHeldFriendLink()
        }
        // Only a real sign-out forgets it: sign-up signs a new account in and out on the way.
        .onReceive(firebase.userDidSignOut) { _ in HeldFriendLink().clear() }
        .onChange(of: appState.reportErrorMessage) { _, message in
            guard let message else { return }
            NoticeCenter.shared.show(Notice(
                icon: "sparkles",
                title: "Report unavailable",
                message: message,
                actions: [NoticeAction("OK") { appState.reportErrorMessage = nil }]
            ))
        }
        .onChange(of: appState.activeWarnings.count) { _, count in presentDrinkWarnings(count: count) }
        .onChange(of: appState.showWaterNudge) { _, nudging in presentWaterNudge(nudging) }
        // A nudge held back by a warning, or pushed off screen by another notice, comes
        // back once nothing is in front of it.
        .onChange(of: appState.activeWarnings.isEmpty) { _, empty in
            if empty { representWaterNudgeIfNeeded() }
        }
        .modifier(OnNoticeCleared { noticeCleared() })
        .onChange(of: firebase.isSignedIn) { _, signedIn in
            // Re-check the country on every fresh login. Sign-out → sign-in
            // re-arms the one-shot detector; the next HomeView.task fires it.
            if signedIn { countryDetector.resetSession() }
            path = NavigationPath()
            if signedIn {
                handleFriendLink()
                handlePendingActivity()
            }
            if !signedIn {
                router.selectedTab = .launch
                router.pendingFriendLink = nil
                router.pendingActivity = nil
                // A "Posted" toast's Undo belongs to the account that posted.
                ToastCenter.shared.dismissAll()
            }
        }
        // `path` is state on RootView, so it outlives the NavigationStack that
        // reads it. The Group above tears that stack down whenever the gate
        // changes branch and builds a fresh one on the way back, and SwiftUI
        // then restores whatever route the old path still held.
        //
        // That is how signing up landed the user back on the login screen:
        // "Create Account" on the signed-out home pushes `.auth`, signing in
        // flips the branch to OnboardingView before that pushed view can pop
        // itself, and the moment onboarding finished the rebuilt stack
        // re-pushed AuthView — seconds after they had just signed in. Clearing
        // the path on a branch change keeps a route from one state out of the
        // next.
        .onChange(of: appState.userProfile.onboardingComplete) { _, _ in
            path = NavigationPath()
        }
        .sheet(item: Binding<CountryDetectionResult?>(
            get: {
                // Detection runs every login, but the sheet only shows when
                // the detected country differs from the stored one and is not
                // the one the user explicitly dismissed last time.
                // A sheet would present above the update overlay.
                guard !updateRequired, let r = countryDetector.result else { return nil }
                let code: String = {
                    switch r {
                    case .matched(let c):           return c.countryCode
                    case .unknownCountry(let c, _): return c
                    }
                }()
                return appState.shouldPromptForDetectedCountry(code) ? r : nil
            },
            set: { _ in countryDetector.dismissResult() }
        )) { result in
            let dismissCode: String = {
                switch result {
                case .matched(let c):           return c.countryCode
                case .unknownCountry(let c, _): return c
                }
            }()
            CountryDetectedSheet(
                result: result,
                currentCountry: appState.userProfile.legalBACLimit,
                driverType: appState.userProfile.driverType,
                onApply: { country in
                    appState.applyDetectedCountry(country)
                    countryDetector.dismissResult()
                },
                onKeepMine: {
                    appState.dismissDetectedCountry(dismissCode)
                    countryDetector.dismissResult()
                },
                onDontAskAgain: {
                    appState.disableCountryDetection()
                    countryDetector.disable()
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

/// Calls `action` each time the notice on screen goes away, in the view update after
/// it, so the dismissed notice's own handler has already run. A modifier of its own so
/// RootView's body isn't rebuilt for every notice.
private struct OnNoticeCleared: ViewModifier {
    let action: () -> Void

    @ObservedObject private var notices = NoticeCenter.shared

    func body(content: Content) -> some View {
        content.onChange(of: notices.current?.id) { _, id in
            if id == nil { action() }
        }
    }
}

