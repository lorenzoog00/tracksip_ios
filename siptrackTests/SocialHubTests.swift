//
//  SocialHubTests.swift
//  siptrackTests
//

import Testing
import Foundation
import CoreGraphics
import UIKit
@testable import siptrack

@MainActor
struct SocialHubTests {
    @Test func appOpensOnSocial() {
        #expect(AppTab.launch == .social)
    }

    @Test func driverAtOrOverTheWarningLineIsWarned() {
        #expect(DrinkGate.threshold(drivingMode: true, projectedPeak: 0.04, peakWithout: 0.04, driveWarnAt: 0.04, ceiling: nil)?.label == "driving limit")
    }

    @Test func ceilingWarnsOnlyOnTheDrinkThatCrossesIt() {
        #expect(DrinkGate.threshold(drivingMode: false, projectedPeak: 0.09, peakWithout: 0.07, driveWarnAt: 0.04, ceiling: 0.08)?.label == "your ceiling")
        #expect(DrinkGate.threshold(drivingMode: false, projectedPeak: 0.10, peakWithout: 0.09, driveWarnAt: 0.04, ceiling: 0.08)?.label == nil)
    }

    @Test func noLimitsNoWarning() {
        #expect(DrinkGate.threshold(drivingMode: false, projectedPeak: 0.2, peakWithout: 0.1, driveWarnAt: 0.04, ceiling: nil)?.label == nil)
    }

    @Test func stampReadsDrinkNumberAndBAC() {
        #expect(PhotoStamp.text(drinkName: "Margarita", drinkNumber: 3, bac: 0.0614) == "Margarita · drink 3 · 0.061%")
    }

    @Test func stampWithoutBAC() {
        #expect(PhotoStamp.text(drinkName: "IPA", drinkNumber: 2, bac: nil) == "IPA · drink 2")
    }

    @Test func stampBeforeAnyDrink() {
        #expect(PhotoStamp.text(drinkName: nil, drinkNumber: 0, bac: 0) == "Night just started")
    }

    @Test func stampFallsBackToDrinkWhenTypeIsGone() {
        #expect(PhotoStamp.text(drinkName: nil, drinkNumber: 3, bac: 0.0614) == "Drink · drink 3 · 0.061%")
        #expect(PhotoStamp.text(drinkName: nil, drinkNumber: 1, bac: nil) == "Drink · drink 1")
    }

    @Test func stampSpokenForVoiceOver() {
        #expect(PhotoStamp.spokenText(drinkName: "Margarita", drinkNumber: 3, bac: 0.0614) == "Margarita, drink 3, BAC 0.061 percent")
        #expect(PhotoStamp.spokenText(drinkName: nil, drinkNumber: 2, bac: nil) == "Drink, drink 2")
        #expect(PhotoStamp.spokenText(drinkName: nil, drinkNumber: 0, bac: 0) == "Night just started")
    }

    @Test func doubleEntryCountsTwice() {
        let beer = DrinkType(id: "beer", name: "Beer", defaultVolumeMl: 355, defaultAbv: 5, caloriesPerServing: 150, isPreset: true, icon: "beer-outline", colorHex: nil)
        let margarita = DrinkType(id: "margarita", name: "Margarita", defaultVolumeMl: 120, defaultAbv: 13, caloriesPerServing: 200, isPreset: true, icon: "restaurant", colorHex: nil)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let entries = [
            DrinkEntry(id: "a", eventId: "e1", drinkTypeId: "beer", timestamp: t0, quantity: 1, comment: nil, volumeOverrideMl: nil, abvOverride: nil),
            DrinkEntry(id: "b", eventId: "e1", drinkTypeId: "margarita", timestamp: t0.addingTimeInterval(600), quantity: 2, comment: nil, volumeOverrideMl: nil, abvOverride: nil),
            DrinkEntry(id: "c", eventId: "other", drinkTypeId: "beer", timestamp: t0.addingTimeInterval(1200), quantity: 5, comment: nil, volumeOverrideMl: nil, abvOverride: nil)
        ]
        let stamp = PhotoStamp.make(eventId: "e1", entries: entries, drinkTypes: [beer, margarita], bac: 0.05, showBAC: true)
        #expect(stamp.drinkNumber == 3)
        #expect(stamp.drinkName == "Margarita")
        #expect(stamp.drinkIcon == "restaurant")
        #expect(stamp.bac == 0.05)
        let hidden = PhotoStamp.make(eventId: "e1", entries: entries, drinkTypes: [beer, margarita], bac: 0.05, showBAC: false)
        #expect(hidden.bac == nil)
    }

    // MARK: - Notice hosts

    @Test func rootRendersWhenNoSheetHostIsOnScreen() {
        let hosts = NoticeHostStack()
        #expect(hosts.rendersOnRoot)
    }

    @Test func aSheetHostOnTopSuppressesTheRoot() {
        let sheet = UUID()
        var hosts = NoticeHostStack()
        hosts.push(sheet)
        #expect(hosts.renders(sheet))
        #expect(!hosts.rendersOnRoot)
    }

    @Test func poppingTheLastSheetHostReturnsToTheRoot() {
        let sheet = UUID()
        var hosts = NoticeHostStack()
        hosts.push(sheet)
        hosts.pop(sheet)
        #expect(hosts.rendersOnRoot)
        #expect(!hosts.renders(sheet))
    }

    @Test func closingTheTopSheetHostHandsBackToTheOneUnder() {
        let under = UUID()
        let top = UUID()
        var hosts = NoticeHostStack()
        hosts.push(under)
        hosts.push(top)
        hosts.pop(top)
        #expect(hosts.renders(under))
        #expect(!hosts.renders(top))
        #expect(!hosts.rendersOnRoot)
    }

    @Test func closingASheetHostUnderTheTopKeepsTheTop() {
        let closing = UUID()
        let opening = UUID()
        var hosts = NoticeHostStack()
        hosts.push(closing)
        hosts.push(opening)
        hosts.pop(closing)
        #expect(hosts.renders(opening))
        #expect(!hosts.rendersOnRoot)
        hosts.pop(opening)
        #expect(hosts.rendersOnRoot)
    }

    @Test func aSheetHostThatAppearsAgainMovesToTheTop() {
        let first = UUID()
        let second = UUID()
        var hosts = NoticeHostStack()
        hosts.push(first)
        hosts.push(second)
        hosts.push(first)
        #expect(hosts.renders(first))
        hosts.pop(first)
        #expect(hosts.renders(second))
    }

    @Test func aSheetHostOffScreenNeverRenders() {
        let sheet = UUID()
        var hosts = NoticeHostStack()
        #expect(!hosts.renders(sheet))
        hosts.push(sheet)
        hosts.pop(sheet)
        hosts.pop(sheet)
        #expect(!hosts.renders(sheet))
        #expect(hosts.rendersOnRoot)
    }

    // MARK: - Safety warnings before the water nudge

    private var pendingWarning: DrinkWarning {
        DrinkWarning(kind: .bacExceeded, title: "Do Not Drive", message: "Arrange a sober ride.", severity: .danger)
    }

    @Test func waterNudgeWaitsWhileAWarningIsPending() {
        #expect(!WarningQueue.shouldShowWaterNudge(activeWarnings: [pendingWarning]))
    }

    @Test func waterNudgeShowsOnceWarningsAreDismissed() {
        #expect(WarningQueue.shouldShowWaterNudge(activeWarnings: []))
    }

    @Test func heldWaterNudgeComesBackOnceNothingIsShowing() {
        #expect(WarningQueue.shouldRepresentWaterNudge(showWaterNudge: true, activeWarnings: [], noticeShowing: false))
    }

    @Test func heldWaterNudgeNeverCoversANotice() {
        #expect(!WarningQueue.shouldRepresentWaterNudge(showWaterNudge: true, activeWarnings: [], noticeShowing: true))
    }

    @Test func heldWaterNudgeWaitsForAPendingWarning() {
        #expect(!WarningQueue.shouldRepresentWaterNudge(showWaterNudge: true, activeWarnings: [pendingWarning], noticeShowing: false))
    }

    @Test func answeredWaterNudgeStaysGone() {
        #expect(!WarningQueue.shouldRepresentWaterNudge(showWaterNudge: false, activeWarnings: [], noticeShowing: false))
    }

    // MARK: - Drive countdown

    @Test func driveCountdownText() {
        let countdown = DriveCountdown(hoursRemaining: 1.5)
        #expect(countdown.compactText == "~1h 30m")
        #expect(countdown.spokenText == "1 hour 30 minutes")
        #expect(DriveCountdown(hoursRemaining: 0.25).compactText == "~15m")
        #expect(DriveCountdown(hoursRemaining: 0.25).spokenText == "15 minutes")
        #expect(DriveCountdown(hoursRemaining: 2).spokenText == "2 hours")
        #expect(DriveCountdown(hoursRemaining: 0).isZero)
    }

    // MARK: - Post inset corner

    /// A post 360 pt wide with its small photo 16 pt in from the top left.
    private let postSize = CGSize(width: 360, height: 480)
    private let topLeftInset = CGRect(x: 16, y: 16, width: 100, height: 133)

    @Test func insetMirrorsIntoTheTopRight() {
        #expect(PostInsetCorner.topLeading.rect(from: topLeftInset, in: postSize) == topLeftInset)
        #expect(PostInsetCorner.topTrailing.rect(from: topLeftInset, in: postSize)
                == CGRect(x: 244, y: 16, width: 100, height: 133))
        #expect(PostInsetCorner.topLeading.opposite == .topTrailing)
        #expect(PostInsetCorner.topTrailing.opposite == .topLeading)
    }

    @Test func insetDragStaysBetweenTheCorners() {
        // From the left: rightwards only, at most to the other corner, 228 pt across.
        #expect(PostInsetCorner.topLeading.dragOffset(50, from: topLeftInset, in: postSize) == 50)
        #expect(PostInsetCorner.topLeading.dragOffset(-20, from: topLeftInset, in: postSize) == 0)
        #expect(PostInsetCorner.topLeading.dragOffset(500, from: topLeftInset, in: postSize) == 228)
        // From the right: leftwards only.
        #expect(PostInsetCorner.topTrailing.dragOffset(-50, from: topLeftInset, in: postSize) == -50)
        #expect(PostInsetCorner.topTrailing.dragOffset(20, from: topLeftInset, in: postSize) == 0)
        #expect(PostInsetCorner.topTrailing.dragOffset(-500, from: topLeftInset, in: postSize) == -228)
    }

    @Test func insetSettlesInTheCornerItIsHeadingFor() {
        // Its middle starts 66 pt in; the post's middle is at 180.
        #expect(PostInsetCorner.topLeading.settled(projectedX: 40, from: topLeftInset, in: postSize) == .topLeading)
        #expect(PostInsetCorner.topLeading.settled(projectedX: 150, from: topLeftInset, in: postSize) == .topTrailing)
        // From the right, its middle at 294: back past the post's middle, or not far enough.
        #expect(PostInsetCorner.topTrailing.settled(projectedX: -150, from: topLeftInset, in: postSize) == .topLeading)
        #expect(PostInsetCorner.topTrailing.settled(projectedX: -100, from: topLeftInset, in: postSize) == .topTrailing)
    }

    @Test func onlyASidewaysDragMovesTheInset() {
        #expect(PostInsetCorner.isSideways(CGSize(width: 30, height: 5)))
        #expect(PostInsetCorner.isSideways(CGSize(width: -30, height: 10)))
        #expect(!PostInsetCorner.isSideways(CGSize(width: 5, height: 30)))
        #expect(!PostInsetCorner.isSideways(CGSize(width: 10, height: -30)))
    }

    // MARK: - Settings

    @Test func accountRowSaysWhetherAPhoneIsAdded() {
        #expect(SettingsCopy.accountDetail(isSignedIn: true, hasPhone: true) == "Phone added")
        #expect(SettingsCopy.accountDetail(isSignedIn: true, hasPhone: false) == "Add phone")
        #expect(SettingsCopy.accountDetail(isSignedIn: false, hasPhone: false) == "Sign in")
    }

    @Test func proRowSaysUpgradeUntilMember() {
        #expect(SettingsCopy.proDetail(isPro: false) == "Upgrade")
        #expect(SettingsCopy.proDetail(isPro: true) == "Member")
    }

    @Test func aiRowIsOffUntilTurnedOn() {
        #expect(SettingsCopy.aiDetail(enabled: nil) == "Off")
        #expect(SettingsCopy.aiDetail(enabled: false) == "Off")
        #expect(SettingsCopy.aiDetail(enabled: true) == "On")
    }

    @Test func bodyRowShowsTheWeightAndTheLimitInUse() {
        var profile = UserProfile()
        profile.weightKg = 62
        profile.bacLimit = 0.08
        #expect(SettingsCopy.bodyDetail(profile) == "62 kg · 0.08%")
        // With a country set, its limit for the driver type, not the manual one.
        profile.countryCode = "AR"
        profile.driverType = .novice
        #expect(SettingsCopy.bodyDetail(profile) == "62 kg · 0.02%")
    }

    @Test func profileCardShowsTheUsernameOnlyUnderAName() {
        #expect(SettingsCopy.headerSubtitle(username: "lorenzo", hasName: true) == "@lorenzo · Edit profile")
        #expect(SettingsCopy.headerSubtitle(username: "lorenzo", hasName: false) == "Edit profile")
    }

    @Test func aHalfTypedWeightIsNeverSaved() {
        #expect(BodyFieldRules.weight("7") == nil)
        #expect(BodyFieldRules.weight("") == nil)
        #expect(BodyFieldRules.weight("301") == nil)
        #expect(BodyFieldRules.weight("30") == 30)
        #expect(BodyFieldRules.weight("75") == 75)
        #expect(BodyFieldRules.weight("300") == 300)
    }

    @Test func optionalBodyFieldsClearWhenEmptiedAndRejectTheRest() {
        #expect(BodyFieldRules.height("") == .cleared)
        #expect(BodyFieldRules.height("17") == .rejected)
        #expect(BodyFieldRules.height("175") == .value(175))
        #expect(BodyFieldRules.birthYear("", currentYear: 2026) == .cleared)
        #expect(BodyFieldRules.birthYear("199", currentYear: 2026) == .rejected)
        #expect(BodyFieldRules.birthYear("2026", currentYear: 2026) == .rejected)
        #expect(BodyFieldRules.birthYear("1995", currentYear: 2026) == .value(1995))
    }

    @Test func aFieldSavesOnlyWhatWasTypedSinceItWasTapped() {
        // Typed 75 over the 70 shown and saved.
        #expect(BodyFieldRules.shouldCommit(text: "75", atFocus: "70", saved: "70"))
        // Tapped in and out of a page left open while the other tab saved 75: its old
        // 70 is not written back.
        #expect(!BodyFieldRules.shouldCommit(text: "70", atFocus: "70", saved: "75"))
        // Typed, then typed back to what it was.
        #expect(!BodyFieldRules.shouldCommit(text: "70", atFocus: "70", saved: "70"))
        // Typed what is already saved.
        #expect(!BodyFieldRules.shouldCommit(text: "75", atFocus: "70", saved: "75"))
        // Emptied an optional field.
        #expect(BodyFieldRules.shouldCommit(text: "", atFocus: "175", saved: "175"))
    }

    @Test func guideAndAILinksLandOnTheirSettingsPage() {
        #expect(ProfileGuideTarget.water.settingsPage == .notifications)
        #expect(ProfileGuideTarget.calories.settingsPage == .notifications)
        #expect(ProfileGuideTarget.analysis.settingsPage == .aiFeatures)
        #expect(Route.enableAIReports == .settings(.aiFeatures))
    }

    @Test func settingsFooterNamesTheAppAndTheBuild() {
        #expect(AppVersion.footer(shortVersion: "1.0.12", build: "202611300618") == "Tracksip 1.0.12 (202611300618)")
        #expect(AppVersion.footer(shortVersion: "1.0.12", build: nil) == "Tracksip 1.0.12")
        #expect(AppVersion.footer(shortVersion: nil, build: "42") == "Tracksip — (42)")
    }

    // MARK: - Orientation

    @Test func iPhoneStaysPortraitUnlessTheChartAllowsMore() {
        // The night camera and every other screen: portrait only.
        #expect(AppOrientation.mask(isPad: false, allowed: .portrait) == .portrait)
        // The full-screen chart widens it while it is up.
        #expect(AppOrientation.mask(isPad: false, allowed: [.portrait, .landscape]) == [.portrait, .landscape])
        // iPad keeps every orientation for Split View.
        #expect(AppOrientation.mask(isPad: true, allowed: .portrait) == .all)
    }

    // MARK: - The post trace

    /// Only while the trace is on (`PostTrace.enabled`).
    @Test(.enabled(if: PostTrace.enabled))
    func thePostTraceKeepsLinesUntilTheyAreSent() throws {
        // Other tests' lines first, so this one is in the next batch.
        for _ in 0..<100 {
            guard let earlier = PostTrace.unsent() else { break }
            PostTrace.markSent(lines: earlier.lines)
        }
        let tag = "trace-test-\(UUID().uuidString.prefix(8))"
        PostTrace.log(tag, "photo=abc123")
        let batch = try #require(PostTrace.unsent())
        #expect(batch.text.contains("\(tag) photo=abc123"))
        #expect(batch.text.count <= PostTrace.maxSend)
        // A server that doesn't log traces answers without `traced`: the lines stay.
        PostTrace.handleAnswer(["warm": true], lines: batch.lines)
        #expect(PostTrace.unsent()?.text.contains(tag) == true)
        // One that logged them says so: exactly those lines go.
        PostTrace.handleAnswer(["warm": true, "traced": true], lines: batch.lines)
        #expect(PostTrace.unsent()?.text.contains(tag) != true)
    }

    /// Off, it keeps nothing and sends nothing, and an earlier build's lines go.
    @Test(.disabled(if: PostTrace.enabled))
    func thePostTraceOffKeepsNothing() {
        PostTrace.log("trace-off-test", "photo=abc123")
        #expect(PostTrace.unsent() == nil)
        PostTrace.removeLeftovers()
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PostTrace", isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: folder.path) == false)
    }

    @Test func thePostTraceKeepsOnlyTheEndOfAnId() {
        #expect(PostTrace.short("AbCdEfGhIjKlMnOpQrSt") == "OpQrSt")
    }

    // MARK: - The feed's rows

    @Test func aPostOnItsWayHasItsOwnRowInTheFeed() {
        let queued = QueuedPost(
            photoId: "AbCdEfGhIjKlMnOpQrSt", localAssetId: "f00d/1800000000000-0.jpg", eventId: "night-1",
            startedAt: 1_800_000_000_000, takenAt: Date(timeIntervalSince1970: 1_800_000_100),
            drinkName: nil, drinkIcon: nil, drinkNumber: 1, bac: nil,
            attempts: 1, nextAttemptAt: Date(timeIntervalSince1970: 1_800_000_100), state: .uploading
        )
        // Never the id of its posted card (`PhotoFeedItem.id` is the photo id): sharing one
        // in the feed's LazyVStack kept "Posting…" on screen after it posted.
        #expect(queued.feedRowID != queued.photoId)
        #expect(queued.feedRowID == "pending-AbCdEfGhIjKlMnOpQrSt")
    }


    @Test func anEndedBubbleSaysHowLongAgo() {
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(LiveNowLabel.ended(since: end, now: end.addingTimeInterval(20)) == "ended now")
        #expect(LiveNowLabel.ended(since: end, now: end.addingTimeInterval(12 * 60)) == "ended 12m")
        #expect(LiveNowLabel.ended(since: end, now: end.addingTimeInterval(2 * 3600 + 300)) == "ended 2h")
        // A bad date never traps.
        #expect(LiveNowLabel.ended(since: .distantFuture, now: end) == "ended now")
    }

    @Test func theNightSheetGroupsDrinksInTheOrderTheyWereHad() {
        #expect(FriendNightPeek.drinkSummary(["Beer", "Tequila", "Beer"]) == "2 × Beer · 1 × Tequila")
        #expect(FriendNightPeek.drinkSummary([]) == "")
        #expect(FriendNightPeek.total(1) == "1 drink")
        #expect(FriendNightPeek.total(3) == "3 drinks")
    }

    // MARK: - Which stack a route opens on

    @Test func nightScreensOpenOnNights() {
        #expect(RouteHost.opensOnNights(.event("n1")))
        #expect(RouteHost.opensOnNights(.guidedEvent("n1", .drinks)))
        #expect(RouteHost.opensOnNights(.guidedEvent("n1", .water)))
        #expect(RouteHost.opensOnNights(.summary("n1")))
        #expect(RouteHost.opensOnNights(.stories("n1")))
        // The calendar's rows push summaries and stories.
        #expect(RouteHost.opensOnNights(.calendar))
    }

    @Test func settingsAndItsGuidesOpenWhereverTheyAre() {
        #expect(!RouteHost.opensOnNights(.profile))
        #expect(!RouteHost.opensOnNights(.settings(.account)))
        #expect(!RouteHost.opensOnNights(.guidedProfile(.water)))
        #expect(!RouteHost.opensOnNights(.gettingStarted))
        #expect(!RouteHost.opensOnNights(.guidedDrinkCalories))
        #expect(!RouteHost.opensOnNights(.enableAIReports))
        #expect(!RouteHost.opensOnNights(.coach))
    }

    @Test func socialNeverPushesANightButNightsPushesEverything() {
        // Getting Started's "Show me where to log a drink", opened from Social's Settings.
        #expect(!RouteHost.social.pushes(.guidedEvent("n1", .drinks)))
        #expect(!RouteHost.social.pushes(.event("n1")))
        #expect(RouteHost.social.pushes(.gettingStarted))
        #expect(RouteHost.social.pushes(.guidedProfile(.calories)))
        #expect(RouteHost.nights.pushes(.guidedEvent("n1", .drinks)))
        #expect(RouteHost.nights.pushes(.summary("n1")))
        #expect(RouteHost.nights.pushes(.gettingStarted))
    }

    // MARK: - Launch logo and posting photo

    private func launch(sessionKnown: Bool = true, signedIn: Bool = true, onboardingComplete: Bool = true,
                        restoringProfile: Bool = false, socialShowing: Bool = true, profileLoaded: Bool = true,
                        hasUsername: Bool = true, feedAnswered: Bool = true) -> LaunchReadiness {
        LaunchReadiness(sessionKnown: sessionKnown, signedIn: signedIn, onboardingComplete: onboardingComplete,
                        restoringProfile: restoringProfile, socialShowing: socialShowing,
                        profileLoaded: profileLoaded, hasUsername: hasUsername, feedAnswered: feedAnswered)
    }

    @Test func theLaunchLogoWaitsForThePhonesFilesToBeRead() {
        // iOS started the app before the first unlock after a restart (a dead battery
        // with a Live Activity up): nothing is known about this account yet.
        var locked = launch(signedIn: true, onboardingComplete: false)
        locked.localDataReady = false
        #expect(!locked.isReady)
        var lockedSignedOut = launch(signedIn: false)
        lockedSignedOut.localDataReady = false
        #expect(!lockedSignedOut.isReady)
    }

    private func root(localDataReady: Bool = true, sessionKnown: Bool = true, signedIn: Bool = true,
                      welcomeDismissed: Bool = false, onboardingComplete: Bool = true,
                      restoringProfile: Bool = false) -> RootScreen {
        RootScreen.pick(localDataReady: localDataReady, sessionKnown: sessionKnown, signedIn: signedIn,
                        welcomeDismissed: welcomeDismissed, onboardingComplete: onboardingComplete,
                        restoringProfile: restoringProfile)
    }

    @Test func anUnreadProfileNeverSendsAnAccountToOnboarding() {
        // The bug: an unread profile reads as "not set up" and asked for the weight again.
        #expect(RootScreen.pick(localDataReady: false, sessionKnown: true, signedIn: true, welcomeDismissed: true,
                                onboardingComplete: false, restoringProfile: false) == .loadingLocalData)
        #expect(RootScreen.pick(localDataReady: true, sessionKnown: true, signedIn: true, welcomeDismissed: true,
                                onboardingComplete: true, restoringProfile: false) == .tabs)
        // A real new account still gets onboarding, once the cloud has answered.
        #expect(RootScreen.pick(localDataReady: true, sessionKnown: true, signedIn: true, welcomeDismissed: true,
                                onboardingComplete: false, restoringProfile: true) == .restoringProfile)
        #expect(RootScreen.pick(localDataReady: true, sessionKnown: true, signedIn: true, welcomeDismissed: true,
                                onboardingComplete: false, restoringProfile: false) == .onboarding)
        // Still first: unread files say nothing about being signed out either.
        #expect(root(localDataReady: false, signedIn: false) == .loadingLocalData)
    }

    // MARK: - Welcome and guided sign-up

    @Test func signedOutOpensOnTheWelcomeUntilNotNow() {
        // A fresh install, or a sign-out: the welcome, never Social's "Connecting…".
        #expect(root(signedIn: false, onboardingComplete: false) == .welcome)
        #expect(root(signedIn: false, onboardingComplete: true) == .welcome)
        // "Not now": the tabs, with their signed-out screens.
        #expect(root(signedIn: false, welcomeDismissed: true, onboardingComplete: false) == .tabs)
    }

    @Test func theWelcomeWaitsUntilSignInIsKnown() {
        // isSignedIn is false until Firebase answers: not yet "signed out".
        #expect(root(sessionKnown: false, signedIn: false) == .loadingLocalData)
        #expect(root(sessionKnown: false, signedIn: false, welcomeDismissed: true) == .loadingLocalData)
    }

    @Test func aSignedInAccountNeverSeesTheWelcome() {
        // Signing in from the welcome moves on by itself, whatever the flag still says.
        #expect(root(signedIn: true, welcomeDismissed: false) == .tabs)
        #expect(root(signedIn: true, welcomeDismissed: false, onboardingComplete: false) == .onboarding)
        #expect(root(signedIn: true, welcomeDismissed: false, onboardingComplete: false,
                     restoringProfile: true) == .restoringProfile)
    }

    @Test func aNewAccountIsGuidedThroughEveryStepInOrder() {
        #expect(GuidedSetup.steps(profileKnown: true, hasUsername: false, bodyDone: false,
                                  disclaimerAccepted: false, phoneDone: false)
                == [.username, .body, .disclaimer, .phone])
    }

    @Test func guidedSetupSkipsWhatIsAlreadyDone() {
        // A returning account that already has a username.
        #expect(GuidedSetup.steps(profileKnown: true, hasUsername: true, bodyDone: false,
                                  disclaimerAccepted: false, phoneDone: false) == [.body, .disclaimer, .phone])
        // Body saved on an earlier try; a number already linked or answered.
        #expect(GuidedSetup.steps(profileKnown: true, hasUsername: true, bodyDone: true,
                                  disclaimerAccepted: false, phoneDone: true) == [.disclaimer])
        // An accepted disclaimer means the body step came before it.
        #expect(GuidedSetup.steps(profileKnown: true, hasUsername: true, bodyDone: false,
                                  disclaimerAccepted: true, phoneDone: false) == [.phone])
        // Nothing left: the flow ends at once.
        #expect(GuidedSetup.steps(profileKnown: true, hasUsername: true, bodyDone: true,
                                  disclaimerAccepted: true, phoneDone: true).isEmpty)
    }

    @Test func anUnknownUsernameIsLeftToSocial() {
        // Offline, or the profile listener failed: sign-up never waits on it, and Social
        // asks for the username once it connects.
        #expect(GuidedSetup.steps(profileKnown: false, hasUsername: false, bodyDone: false,
                                  disclaimerAccepted: false, phoneDone: false) == [.body, .disclaimer, .phone])
    }

    @Test func onlyTheBodyStepCanBeGoneBackTo() {
        let plan: [SignUpStep] = [.username, .body, .disclaimer, .phone]
        #expect(!GuidedSetup.canGoBack(from: 0, in: plan))
        // The username is claimed on the server: Back would only offer a rename.
        #expect(!GuidedSetup.canGoBack(from: 1, in: plan))
        #expect(GuidedSetup.canGoBack(from: 2, in: plan))
        // The disclaimer is accepted and saved before the phone step.
        #expect(!GuidedSetup.canGoBack(from: 3, in: plan))
        #expect(!GuidedSetup.canGoBack(from: 0, in: [.disclaimer, .phone]))
        #expect(!GuidedSetup.canGoBack(from: 5, in: plan))
    }

    @Test func weightTakesAPointOrACommaWithinLimits() {
        #expect(GuidedSetup.weightKg("70") == 70)
        #expect(GuidedSetup.weightKg("72,5") == 72.5)
        #expect(GuidedSetup.weightKg(" 80.5 ") == 80.5)
        #expect(GuidedSetup.weightKg("30") == 30)
        #expect(GuidedSetup.weightKg("300") == 300)
        #expect(GuidedSetup.weightKg("") == nil)
        #expect(GuidedSetup.weightKg("29.9") == nil)
        #expect(GuidedSetup.weightKg("301") == nil)
        #expect(GuidedSetup.weightKg("seventy") == nil)
    }

    @Test func heightAndBirthYearAreOptionalButChecked() {
        #expect(GuidedSetup.heightCm("180") == 180)
        #expect(GuidedSetup.heightCm("172,5") == 172.5)
        #expect(GuidedSetup.heightCm("99") == nil)
        #expect(GuidedSetup.heightCm("251") == nil)
        #expect(GuidedSetup.birthYear("1995", currentYear: 2026) == 1995)
        #expect(GuidedSetup.birthYear("1900", currentYear: 2026) == nil)
        #expect(GuidedSetup.birthYear("2026", currentYear: 2026) == nil)
        // Left empty is fine; something unreadable holds Continue back.
        #expect(GuidedSetup.optionalEntryIsValid("", hasValue: false))
        #expect(GuidedSetup.optionalEntryIsValid("  ", hasValue: false))
        #expect(GuidedSetup.optionalEntryIsValid("180", hasValue: true))
        #expect(!GuidedSetup.optionalEntryIsValid("18", hasValue: false))
    }

    @Test func socialSignedOutAsksForAnAccountInsteadOfConnecting() {
        #expect(SocialRootStage.pick(signedIn: false, profileLoaded: false, profileFailed: false,
                                     hasUsername: false) == .signedOut)
        #expect(SocialRootStage.pick(signedIn: false, profileLoaded: false, profileFailed: true,
                                     hasUsername: false) == .signedOut)
    }

    @Test func socialSaysWhenItCouldNotConnect() {
        #expect(SocialRootStage.pick(signedIn: true, profileLoaded: false, profileFailed: false,
                                     hasUsername: false) == .connecting)
        #expect(SocialRootStage.pick(signedIn: true, profileLoaded: false, profileFailed: true,
                                     hasUsername: false) == .couldNotConnect)
        // A late answer wins over the failure.
        #expect(SocialRootStage.pick(signedIn: true, profileLoaded: true, profileFailed: true,
                                     hasUsername: true) == .feed)
        #expect(SocialRootStage.pick(signedIn: true, profileLoaded: true, profileFailed: false,
                                     hasUsername: false) == .chooseUsername)
    }

    @Test func theLaunchLogoStepsAsideForCouldNotConnect() {
        var failed = launch(profileLoaded: false, hasUsername: false, feedAnswered: false)
        failed.profileFailed = true
        #expect(failed.isReady)
        #expect(!launch(profileLoaded: false, hasUsername: false, feedAnswered: false).isReady)
    }

    @Test func consentAndTrackingWaitForTheTabs() {
        #expect(!ConsentTiming.mayPrompt(screen: .welcome, updateRequired: false, covered: false))
        #expect(!ConsentTiming.mayPrompt(screen: .onboarding, updateRequired: false, covered: false))
        #expect(!ConsentTiming.mayPrompt(screen: .restoringProfile, updateRequired: false, covered: false))
        #expect(!ConsentTiming.mayPrompt(screen: .loadingLocalData, updateRequired: false, covered: false))
        // Not over the launch logo or the update wall either.
        #expect(!ConsentTiming.mayPrompt(screen: .tabs, updateRequired: false, covered: true))
        #expect(!ConsentTiming.mayPrompt(screen: .tabs, updateRequired: true, covered: false))
        #expect(ConsentTiming.mayPrompt(screen: .tabs, updateRequired: false, covered: false))
    }

    @Test func verificationResendCountsDownInWholeSeconds() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(EmailVerificationView.resendWait(until: now.addingTimeInterval(29.2), now: now) == 30)
        #expect(EmailVerificationView.resendWait(until: now.addingTimeInterval(1), now: now) == 1)
        #expect(EmailVerificationView.resendWait(until: now, now: now) == 0)
        #expect(EmailVerificationView.resendWait(until: now.addingTimeInterval(-5), now: now) == 0)
    }

    @Test func theLaunchLogoWaitsForSignInToBeKnown() {
        // isSignedIn is false until Firebase answers: not yet "signed out".
        #expect(!launch(sessionKnown: false, signedIn: false).isReady)
        #expect(launch(signedIn: false, profileLoaded: false, feedAnswered: false).isReady)
    }

    @Test func theLaunchLogoWaitsForSocialsFirstAnswer() {
        // Not "Connecting…", and not a "Choose a username" the next snapshot takes back.
        #expect(!launch(profileLoaded: false, hasUsername: false, feedAnswered: false).isReady)
        #expect(launch(hasUsername: false, feedAnswered: false).isReady)
        // Not a feed still filling in.
        #expect(!launch(feedAnswered: false).isReady)
        #expect(launch().isReady)
        // Nights reads what's on the phone.
        #expect(launch(socialShowing: false, profileLoaded: false, feedAnswered: false).isReady)
    }

    @Test func theLaunchLogoWaitsForAReturningUsersProfile() {
        #expect(!launch(onboardingComplete: false, restoringProfile: true, profileLoaded: false).isReady)
        #expect(launch(onboardingComplete: false, profileLoaded: false, feedAnswered: false).isReady)
    }

    @Test func theLaunchLogoNeverHoldsTheAppLong() {
        // A slow bar connection never holds anyone on the logo.
        #expect(LaunchCover.maxWait <= .seconds(2))
    }

    // MARK: - "Add photo" after a drink

    @Test func aDrinkNudgesAPhotoOnlyWhereItWouldPost() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let nudge = PhotoNudge.after(drinkOn: "n1", activeEventId: "n1", incognito: false,
                                     identity: .username, now: now)
        #expect(nudge == PhotoNudge(eventId: "n1", until: now.addingTimeInterval(10 * 60)))
        // A lock-screen drink often lands before the profile has: such a photo may post.
        #expect(PhotoNudge.after(drinkOn: "n1", activeEventId: "n1", incognito: false,
                                 identity: .unknown, now: now) != nil)
        // Photos that never post: an incognito night, or no username.
        #expect(PhotoNudge.after(drinkOn: "n1", activeEventId: "n1", incognito: true,
                                 identity: .username, now: now) == nil)
        #expect(PhotoNudge.after(drinkOn: "n1", activeEventId: "n1", incognito: false,
                                 identity: .noUsername, now: now) == nil)
        // A drink added to a night that isn't running.
        #expect(PhotoNudge.after(drinkOn: "old", activeEventId: "n1", incognito: false,
                                 identity: .username, now: now) == nil)
        #expect(PhotoNudge.after(drinkOn: "n1", activeEventId: nil, incognito: false,
                                 identity: .username, now: now) == nil)
    }

    @Test func thePhotoNudgeShowsOnItsOwnNightUntilItRunsOut() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let nudge = PhotoNudge(eventId: "n1", until: now.addingTimeInterval(PhotoNudge.duration))
        #expect(PhotoNudge.duration == 10 * 60)
        #expect(nudge.shows(on: "n1", at: now))
        #expect(nudge.shows(on: "n1", at: now.addingTimeInterval(PhotoNudge.duration - 1)))
        #expect(!nudge.shows(on: "n1", at: now.addingTimeInterval(PhotoNudge.duration)))
        #expect(!nudge.shows(on: "n2", at: now))
        #expect(!nudge.shows(on: nil, at: now))
    }

    @Test func aPhotoIsBlurredWhilePostingClearOncePostedAndDimmedWhenItCouldNot() {
        // Its call out, or a first try about to go: "Posting…".
        #expect(PendingPostLook.stage(.uploading, attempts: 1, posted: false, offline: false) == .posting)
        #expect(PendingPostLook.stage(.waiting, attempts: 0, posted: false, offline: false) == .posting)
        // After a try that didn't go through, or offline: "Waiting to post", never a spinner.
        #expect(PendingPostLook.stage(.waiting, attempts: 1, posted: false, offline: false) == .waiting)
        #expect(PendingPostLook.stage(.waiting, attempts: 0, posted: false, offline: true) == .waiting)
        #expect(PendingPostLook.stage(.waiting, attempts: 1, posted: true, offline: false) == .posted)
        #expect(PendingPostLook.stage(.failed, attempts: 4, posted: false, offline: true) == .failed)
        // Nothing sent a while after the shot: it says it is waiting, never spins on.
        let shot = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(PendingPostLook.stage(.waiting, attempts: 0, posted: false, offline: false,
                                      takenAt: shot, now: shot.addingTimeInterval(5)) == .posting)
        #expect(PendingPostLook.stage(.waiting, attempts: 0, posted: false, offline: false,
                                      takenAt: shot, now: shot.addingTimeInterval(20)) == .waiting)
        // A call that is out still spins, however long it takes.
        #expect(PendingPostLook.stage(.uploading, attempts: 1, posted: false, offline: false,
                                      takenAt: shot, now: shot.addingTimeInterval(60)) == .posting)
        #expect(PendingPostLook.photoBlur(.posting) > 0)
        #expect(PendingPostLook.photoBlur(.waiting) > 0)
        #expect(PendingPostLook.photoBlur(.posted) == 0)
        #expect(PendingPostLook.photoBlur(.failed) == 0)
        #expect(PendingPostLook.photoOpacity(.posting) == 1)
        #expect(PendingPostLook.photoOpacity(.posted) == 1)
        #expect(PendingPostLook.photoOpacity(.failed) < 1)
    }

    @Test func aNightFromAnotherTabReplacesTheNightsStack() {
        // The hub's dock opens the same night again and again: never a second copy.
        #expect(RouteHost.replacesNightsStack(with: .event("n1"), fromAnotherTab: true))
        #expect(RouteHost.replacesNightsStack(with: .event("n1"), fromAnotherTab: false))
        // Getting Started on Social: Nights may already show that night.
        #expect(RouteHost.replacesNightsStack(with: .guidedEvent("n1", .drinks), fromAnotherTab: true))
        // Getting Started on Nights: pushed, so Back returns to it.
        #expect(!RouteHost.replacesNightsStack(with: .guidedEvent("n1", .water), fromAnotherTab: false))
        #expect(!RouteHost.replacesNightsStack(with: .summary("n1"), fromAnotherTab: true))
        #expect(!RouteHost.replacesNightsStack(with: .stories("n1"), fromAnotherTab: false))
    }
}
