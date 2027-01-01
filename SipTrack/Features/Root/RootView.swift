import SwiftUI

/// The app's one window: the launch logo, the welcome, onboarding or the tabs, and what plays
/// over them wherever the person is (notices after a drink, Night over, the lock-screen camera,
/// the update wall).
struct RootView: View {
    /// The notices, toasts, prompts and UIKit state, from `AppContainer`.
    let effects: RootEffects

    @Environment(AppLifecycle.self) private var app
    @Environment(SessionStore.self) private var session
    @Environment(ProfileStore.self) private var profileStore
    @Environment(NightStore.self) private var nightStore
    @Environment(LiveNightController.self) private var liveNight
    @Environment(NightOperations.self) private var nightOps
    @Environment(ReportsStore.self) private var reports
    @Environment(Router.self) private var router
    @EnvironmentObject var firebase: FirebaseManager
    @EnvironmentObject var countryDetector: LocationCountryDetector
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.showNotice) private var showNotice
    /// What the camera, What's new and Coach's intro wait on.
    @Environment(\.clock) private var clock
    @State private var path = NavigationPath()
    @State private var updateRequired = false
    /// The launch logo or the update wall covers the app (`LaunchCoverHost`).
    @State private var isCovered = true
    /// The last screen that wasn't onboarding was the cloud restore.
    @State private var followsRestore = false
    /// The welcome is up, or under the screen fading in over it.
    @State private var keepsWelcome = false
    /// A lock-screen camera tap waiting for the app to finish coming to the front.
    @State private var pendingCamera: CameraRequest?

    private var screen: RootScreen {
        RootScreen.pick(
            localDataReady: app.localDataReady,
            sessionKnown: firebase.sessionKnown,
            signedIn: firebase.isSignedIn,
            welcomeDismissed: !session.shouldShowAuth,
            onboardingComplete: profileStore.userProfile.onboardingComplete,
            restoringProfile: session.isRestoringCloudProfile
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
        for _ in 0..<600 {
            if Task.isCancelled { return }
            if effects.appIsActive(), showsTabs, firebase.isSignedIn,
               !session.isRestoringCloudProfile { break }
            try? await clock.sleep(for: .milliseconds(50))
        }
        guard !Task.isCancelled, effects.appIsActive(), showsTabs else { return }

        guard let night = nightStore.activeEvent else {
            showNotice(Notice(
                icon: "moon.zzz.fill",
                title: String(localized: "This night has ended"),
                message: String(localized: "Photos can only be added while the night is running."),
                actions: [NoticeAction(String(localized: "OK"))]
            ))
            return
        }

        // A night camera is already up (the hub's or the night screen's): that one serves,
        // and the screen under it stays where it is.
        if LockScreenCamera.isShowing { return }

        // The night screen underneath, so closing the camera lands there. Put in place at
        // once, with a beat to lay out: the camera is what was asked for.
        let underneath = NavigationPath(.event(night.id))
        if router.selectedTab != .home || path != underneath {
            withoutAnimation {
                router.selectedTab = .home
                path = underneath
            }
            try? await clock.sleep(for: .milliseconds(50))
        }

        // Up to about 6 s of attempts.
        for _ in 0..<12 {
            if Task.isCancelled || LockScreenCamera.isShowing { return }
            let presented = LockScreenCamera.present(event: night)
            try? await clock.sleep(for: .milliseconds(presented ? 700 : 300))
        }
    }

    /// The "Heads up" after a drink (stage change, pace, driving limit). Shown here, the
    /// one view that is always alive, so it appears once wherever the drink was added:
    /// the night screen, the Social hub, the lock screen or the watch.
    private func presentDrinkWarnings(count: Int) {
        guard count > 0 else { return }
        showNotice(Notice(
            icon: "exclamationmark.triangle.fill",
            tone: .danger,
            title: String(localized: "Heads up"),
            message: liveNight.activeWarnings.map(\.message).joined(separator: "\n\n"),
            actions: [NoticeAction(String(localized: "Got it")) {
                liveNight.dismissWarnings()
                // The same drink's water nudge waited behind this.
                presentWaterNudge(liveNight.showWaterNudge)
            }]
        ))
    }

    /// The water nudge after a drink, from here for the same reason. Never over a pending
    /// "Heads up": one notice shows at a time, and the nudge would replace the warning,
    /// which then stays undismissed. "Got it" brings the nudge instead.
    private func presentWaterNudge(_ nudging: Bool) {
        guard nudging, WarningQueue.shouldShowWaterNudge(activeWarnings: liveNight.activeWarnings) else { return }
        showNotice(Notice(
            icon: "drop.fill",
            tone: .water,
            title: String(localized: "Water break"),
            message: String(localized: "You're falling behind on water. A glass now paces the rest of the night."),
            actions: [
                NoticeAction(String(localized: "Add a glass")) {
                    if let eventId = nightStore.activeEvent?.id {
                        nightOps.addWater(eventId: eventId)
                    }
                    liveNight.dismissWaterNudge()
                },
                NoticeAction(String(localized: "Not now"), kind: .quiet) { liveNight.dismissWaterNudge() }
            ]
        ))
    }

    /// The nudge is still owed (neither of its buttons pressed) but nothing is on screen:
    /// a warning held it back, or another notice replaced it and has gone. Never over a
    /// pending "Heads up" or any other notice.
    private func representWaterNudgeIfNeeded() {
        guard WarningQueue.shouldRepresentWaterNudge(
            showWaterNudge: liveNight.showWaterNudge,
            activeWarnings: liveNight.activeWarnings,
            noticeShowing: effects.noticeShowing()
        ) else { return }
        presentWaterNudge(true)
    }

    /// The notice on screen has gone. A "Heads up" only leaves through "Got it", which
    /// clears the warnings, so warnings still pending here mean another notice pushed it
    /// off: it comes back first. Otherwise a nudge still owed.
    private func noticeCleared() {
        presentDrinkWarnings(count: liveNight.activeWarnings.count)
        representWaterNudgeIfNeeded()
    }

    /// What's new, once per update, and only over a quiet screen: anything the user
    /// tapped to get here comes first, and it waits for the next launch instead. Counted
    /// from the launch logo's leaving, so it never lands on a screen just revealed.
    private func presentWhatsNew() async {
        guard WhatsNew.isUnseen, !isCovered else { return }
        try? await clock.sleep(for: .seconds(2))
        guard !Task.isCancelled, showsTabs, firebase.isSignedIn,
              !effects.noticeShowing(), nightStore.activeEvent == nil, nightOps.nightEnding == nil,
              router.pendingCheckIn == nil, router.pendingFriendLink == nil,
              router.pendingActivity == nil, pendingCamera == nil else { return }
        showNotice(Notice(
            icon: "sparkles",
            title: WhatsNew.title,
            message: WhatsNew.message,
            actions: [
                NoticeAction(String(localized: "Notify me")) {
                    WhatsNew.markSeen()
                    Task { await effects.turnOnAppNews() }
                },
                NoticeAction(String(localized: "Not now"), kind: .quiet) { WhatsNew.markSeen() }
            ]
        ))
    }

    /// Coach for accounts from before it came on by default, asked once (`CoachIntro`).
    /// After What's new, and only over a quiet screen; up to a minute for the cloud
    /// profile and that screen, else at the next launch.
    private func presentCoachIntro() async {
        guard firebase.isSignedIn, !isCovered else { return }
        try? await clock.sleep(for: .seconds(4))
        for _ in 0..<60 {
            guard !Task.isCancelled, firebase.isSignedIn, let uid = session.currentUserId else { return }
            let profile = profileStore.userProfile
            if profile.aiReportsEnabled == true || CoachIntro.isAnswered(uid: uid) { return }
            let quiet = showsTabs && !effects.noticeShowing() && nightOps.nightEnding == nil
                && router.pendingCheckIn == nil && router.pendingFriendLink == nil
                && router.pendingActivity == nil && pendingCamera == nil
            if quiet, CoachIntro.shouldAsk(coachOn: false, onboardingComplete: profile.onboardingComplete,
                                           cloudMerged: app.sharedNight.hasAppliedCloudData, answered: false) {
                showNotice(Notice(
                    icon: "sparkles",
                    title: CoachIntro.title,
                    message: CoachIntro.message,
                    actions: [
                        NoticeAction(String(localized: "Turn on Coach")) {
                            CoachIntro.markAnswered(uid: uid)
                            profileStore.setAIReportsEnabled(true)
                        },
                        NoticeAction(String(localized: "Not now"), kind: .quiet) { CoachIntro.markAnswered(uid: uid) }
                    ]
                ))
                return
            }
            try? await clock.sleep(for: .seconds(1))
        }
    }

    /// A friend link. Kept on the phone while it can't show (signed out, onboarding, the
    /// update wall) and brought back by `resumeHeldFriendLink`; otherwise left set for
    /// SocialRootScreen to present and clear.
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
                               sessionStored: session.currentUserId != nil,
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
        // One screen fades into the next. Under the launch logo it only changes: the logo's
        // own fade shows it. The fade rides on the transition, not on the stack, so nothing
        // inside a new screen glides into its place.
        let fade: AnyTransition = isCovered ? .identity : .opacity.animation(DSMotion.fade)
        ZStack {
            // Whole until the next screen covers it: a navigation stack draws nothing from the
            // moment it is taken out, so its own fade out would be a cut to black.
            if screen == .welcome || keepsWelcome {
                WelcomeView().transition(.asymmetric(insertion: fade, removal: .identity))
                    .accessibilityHidden(screen != .welcome)
            }
            switch screen {
            case .loadingLocalData, .restoringProfile:
                RestoringProfileView().transition(fade)
            case .welcome: EmptyView()
            case .onboarding:
                // On top and whole from its first frame after a restore: the same spinner page
                // fading over itself would blink. Its own fade into step one is the only one.
                OnboardingView()
                    .transition(.asymmetric(insertion: followsRestore ? .identity : fade, removal: fade))
                    .zIndex(1)
            case .tabs:
                // The four tabs over the bottom bar, each alive with its own stack so
                // switching keeps each one's place (`AppTabsView`).
                AppTabsView(path: $path)
                // The morning check-in (a tapped morning notification, the Home
                // card or the summary's "Check in"). The binding is read on
                // every render rather than watched with onChange, so a cold
                // launch from the notification, which sets `pendingCheckIn`
                // before this view exists, still presents it once the stored
                // session is restored. It never covers the launch logo or the update wall.
                .sheet(item: Binding<PendingCheckIn?>(
                    get: {
                        guard firebase.isSignedIn, !updateRequired, !isCovered else { return nil }
                        return router.pendingCheckIn
                    },
                    set: { router.pendingCheckIn = $0 }
                )) { pending in
                    MorningCheckInSheet(pending: pending,
                                        opensOnPlan: reports.morningPlans[pending.eventId] != nil,
                                        checkInDue: reports.morningCheckInEventId() == pending.eventId)
                }
                // Gone at once: signing in or out redraws the tabs and pops their stacks,
                // which a fade would show.
                .transition(.asymmetric(insertion: fade, removal: .identity))
            }
        }
        .onChange(of: screen, initial: true) { _, now in
            if now != .onboarding { followsRestore = now == .restoringProfile }
        }
        .task(id: screen == .welcome) {
            if screen != .welcome { try? await clock.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { keepsWelcome = screen == .welcome }
        }
        .preferredColorScheme(.dark)
        // "Night over", over the tabs and their bars. Under the notices: a warning covers it.
        .modifier(NightOverHost(path: $path, isReady: showsTabs, endEditing: effects.endEditing))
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
            if updateRequired { UpdateRequiredView().transition(.opacity.animation(DSMotion.fade)) }
        }
        // Over everything, the wall included: the launch screen until there's content.
        // It also keeps toasts, which draw in a window over this one, off the wall.
        .modifier(LaunchCoverHost(updateRequired: updateRequired, wallToasts: { covered in
            isCovered = covered
            effects.wallToasts(covered)
        }))
        // The tracking prompt waits for the tabs.
        .modifier(ConsentPromptHost(screen: screen, updateRequired: updateRequired,
                                       allowPrompt: effects.allowTrackingPrompt))
        .task(id: [firebase.isSignedIn, isCovered]) { await presentWhatsNew() }
        .task(id: [firebase.isSignedIn, isCovered]) { await presentCoachIntro() }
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
        .task(id: app.localDataReady) {
            guard app.localDataReady else { return }
            await NightPhotoRecovery.adoptOnce(nights: nightStore, sharedNight: app.sharedNight)
        }
        .onAppear {
            handleCameraRequest()
            handleFriendLink()
            handlePendingActivity()
            // A warning or nudge raised before this view existed (a watch or lock-screen
            // drink during launch) would otherwise wait for the next drink.
            presentDrinkWarnings(count: liveNight.activeWarnings.count)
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
        .onChange(of: app.reportErrorMessage) { _, message in
            guard let message else { return }
            showNotice(Notice(
                icon: "sparkles",
                title: String(localized: "Report unavailable"),
                message: message,
                actions: [NoticeAction(String(localized: "OK")) { app.reportErrorMessage = nil }]
            ))
        }
        .onChange(of: liveNight.activeWarnings.count) { _, count in presentDrinkWarnings(count: count) }
        .onChange(of: liveNight.showWaterNudge) { _, nudging in presentWaterNudge(nudging) }
        // A nudge held back by a warning, or pushed off screen by another notice, comes
        // back once nothing is in front of it.
        .onChange(of: liveNight.activeWarnings.isEmpty) { _, empty in
            if empty { representWaterNudgeIfNeeded() }
        }
        .modifier(OnNoticeCleared { noticeCleared() })
        .onChange(of: firebase.isSignedIn) { _, signedIn in
            path = NavigationPath()
            if signedIn {
                // Re-check the country on every fresh login. Sign-out → sign-in
                // re-arms the one-shot detector; Nights' root fires it.
                countryDetector.resetSession()
                handleFriendLink()
                handlePendingActivity()
            } else {
                router.selectedTab = .launch
                router.pendingFriendLink = nil
                router.pendingActivity = nil
                // A "Posted" toast's Undo belongs to the account that posted.
                effects.dismissToasts()
            }
        }
        // `path` outlives the stack that reads it: the switch above drops the tabs' stack
        // and builds a new one on the way back, which opens whatever `path` still holds.
        // That is how signing up from the signed-out tabs once ended back on the sign-up
        // form, the moment onboarding finished. Cleared here, no route crosses over.
        .onChange(of: profileStore.userProfile.onboardingComplete) { _, _ in
            path = NavigationPath()
        }
        .sheet(item: Binding<CountryDetectionResult?>(
            get: {
                // Detection runs every login, but the sheet only shows when
                // the detected country differs from the stored one and is not
                // the one the user explicitly dismissed last time.
                // A sheet would present above the launch logo and the update wall.
                guard !updateRequired, !isCovered, let r = countryDetector.result else { return nil }
                return profileStore.shouldPromptForDetectedCountry(r.countryCode) ? r : nil
            },
            set: { _ in countryDetector.dismissResult() }
        )) { result in
            CountryDetectedSheet(
                result: result,
                currentCountry: profileStore.userProfile.legalBACLimit,
                driverType: profileStore.userProfile.driverType,
                onApply: { country in
                    profileStore.applyDetectedCountry(country)
                    countryDetector.dismissResult()
                },
                onKeepMine: {
                    profileStore.dismissDetectedCountry(result.countryCode)
                    countryDetector.dismissResult()
                },
                onDontAskAgain: {
                    profileStore.disableCountryDetection()
                    countryDetector.disable()
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}
