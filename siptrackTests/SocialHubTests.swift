//
//  SocialHubTests.swift
//  siptrackTests
//

import Testing
import Foundation
import CoreGraphics
import UIKit
import SwiftUI
@testable import siptrack

@MainActor
struct SocialHubTests {
    /// What the prompt was told, and whether a sign-in call is still out.
    @MainActor
    private final class Heard {
        var answers: [Bool] = []
        var isOut = true
    }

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
    }

    // MARK: - Post inset corner

    /// A post 360 pt wide with its small photo 16 pt in from the top left.
    private let postSize = CGSize(width: 360, height: 480)
    private let topLeftInset = CGRect(x: 16, y: 16, width: 100, height: 133)

    @Test func insetMirrorsIntoEachCorner() {
        #expect(PostInsetCorner.topLeading.rect(from: topLeftInset, in: postSize) == topLeftInset)
        #expect(PostInsetCorner.topTrailing.rect(from: topLeftInset, in: postSize)
                == CGRect(x: 244, y: 16, width: 100, height: 133))
        #expect(PostInsetCorner.bottomTrailing.rect(from: topLeftInset, in: postSize)
                == CGRect(x: 244, y: 331, width: 100, height: 133))
        #expect(PostInsetCorner.bottomLeading.rect(from: topLeftInset, in: postSize)
                == CGRect(x: 16, y: 331, width: 100, height: 133))
        // VoiceOver moves it round, clockwise, through all four and back.
        #expect(PostInsetCorner.topLeading.next == .topTrailing)
        #expect(PostInsetCorner.topTrailing.next == .bottomTrailing)
        #expect(PostInsetCorner.bottomTrailing.next == .bottomLeading)
        #expect(PostInsetCorner.bottomLeading.next == .topLeading)
    }

    @Test func insetDragFollowsTheFingerInsideTheMargins() {
        let from = PostInsetCorner.topLeading
        #expect(from.dragOffset(CGSize(width: 50, height: 80), from: topLeftInset, in: postSize)
                == CGSize(width: 50, height: 80))
        // Never out past the margins: 228 pt across, 315 pt down at most.
        #expect(from.dragOffset(CGSize(width: -20, height: 900), from: topLeftInset, in: postSize)
                == CGSize(width: 0, height: 315))
        #expect(PostInsetCorner.bottomTrailing.dragOffset(CGSize(width: -500, height: -500),
                                                          from: topLeftInset, in: postSize)
                == CGSize(width: -228, height: -315))
        // Each edge holds from where it is: no further left, up, right or down.
        #expect(from.dragOffset(CGSize(width: -40, height: -40), from: topLeftInset, in: postSize) == .zero)
        #expect(PostInsetCorner.topTrailing.dragOffset(CGSize(width: 40, height: -40), from: topLeftInset, in: postSize)
                == .zero)
        #expect(PostInsetCorner.bottomTrailing.dragOffset(CGSize(width: 40, height: 40), from: topLeftInset, in: postSize)
                == .zero)
        #expect(PostInsetCorner.bottomLeading.dragOffset(CGSize(width: -40, height: 40), from: topLeftInset, in: postSize)
                == .zero)
    }

    @Test func aLetGoInsetSpringsHomeOnlyWithoutReduceMotion() {
        var spring = Transaction()
        PostInsetDrag.reset(PostInsetDrag(reduceMotion: false), &spring)
        #expect(spring.animation != nil)
        var still = Transaction()
        PostInsetDrag.reset(PostInsetDrag(reduceMotion: true), &still)
        #expect(still.animation == nil)
        // No drag, nothing to animate.
        var none = Transaction()
        PostInsetDrag.reset(nil, &none)
        #expect(none.animation == nil)
    }

    @Test func insetSettlesInTheNearestCorner() {
        // Its middle starts at (66, 82); the post's middle is at (180, 240).
        let from = PostInsetCorner.topLeading
        #expect(from.settled(projected: CGSize(width: 40, height: 40), from: topLeftInset, in: postSize) == .topLeading)
        #expect(from.settled(projected: CGSize(width: 150, height: 0), from: topLeftInset, in: postSize) == .topTrailing)
        #expect(from.settled(projected: CGSize(width: 150, height: 200), from: topLeftInset, in: postSize)
                == .bottomTrailing)
        #expect(from.settled(projected: CGSize(width: 0, height: 200), from: topLeftInset, in: postSize)
                == .bottomLeading)
        // From the bottom right (middle at (294, 397.5)): a flick home, or not far enough.
        let far = PostInsetCorner.bottomTrailing
        #expect(far.settled(projected: CGSize(width: -250, height: -300), from: topLeftInset, in: postSize) == .topLeading)
        #expect(far.settled(projected: CGSize(width: -50, height: -50), from: topLeftInset, in: postSize) == .bottomTrailing)
        #expect(PostInsetCorner.bottomLeading.settled(projected: CGSize(width: 200, height: 0), from: topLeftInset,
                                                      in: postSize) == .bottomTrailing)
        // Exactly on the middle lines, (180, 240), it stays top-left.
        #expect(from.settled(projected: CGSize(width: 114, height: 157.5), from: topLeftInset, in: postSize) == .topLeading)
        #expect(PostInsetCorner.topTrailing.spokenName == "top right")
    }

    // MARK: - Settings

    @Test func profileCardAsksForAPhoneOnlyWhenSignedInWithout() {
        #expect(SettingsCopy.headerPill(isSignedIn: true, hasPhone: true) == nil)
        #expect(SettingsCopy.headerPill(isSignedIn: true, hasPhone: false) == "Add phone")
        #expect(SettingsCopy.headerPill(isSignedIn: false, hasPhone: false) == nil)
    }

    @Test func aiRowIsOffUntilTurnedOn() {
        #expect(SettingsCopy.aiDetail(enabled: nil) == "Off")
        #expect(SettingsCopy.aiDetail(enabled: false) == "Off")
        #expect(SettingsCopy.aiDetail(enabled: true) == "On")
    }

    @Test func bodyAndLimitRowsShowTheWeightAndTheLimitInUse() {
        var profile = UserProfile()
        profile.weightKg = 62
        profile.bacLimit = 0.08
        #expect(SettingsCopy.bodyDetail(profile) == "62 kg")
        #expect(SettingsCopy.limitDetail(profile) == "0.08%")
        // With a country set, its limit for the driver type, not the manual one.
        profile.countryCode = "AR"
        profile.driverType = .novice
        #expect(SettingsCopy.limitDetail(profile) == "0.02%")
    }

    @Test func profileCardShowsTheUsernameOnlyUnderAName() {
        #expect(SettingsCopy.headerSubtitle(username: "lorenzo", hasName: true) == "@lorenzo")
        #expect(SettingsCopy.headerSubtitle(username: "lorenzo", hasName: false) == "Account")
    }

    @Test func lockScreenRowCountsThePlacesTaken() {
        #expect(SettingsCopy.lockScreenDetail(chosen: 0) == "0 of 3")
        #expect(SettingsCopy.lockScreenDetail(chosen: 2) == "2 of 3")
        #expect(SettingsCopy.lockScreenDetail(chosen: 5) == "3 of 3")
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

    // MARK: - The old post trace

    /// The lines an earlier build kept on the phone go (the trace is now breadcrumbs in
    /// Crashlytics, `Monitoring.step`).
    @Test func theOldPostTraceFolderIsRemoved() throws {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PostTrace", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FirebaseMonitoring.removeOldPostTrace()
        #expect(FileManager.default.fileExists(atPath: folder.path) == false)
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
        #expect(FriendNightFormat.drinkLabel(1) == "1 drink")
        #expect(FriendNightFormat.drinkLabel(3) == "3 drinks")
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

    @Test func socialPostsOnlyFromANightThatIsNotIncognitoWithAnAccountThatMayPost() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var night = NightEvent(id: "n", userId: nil, name: nil, startTime: start, endTime: nil, drivingMode: false,
                               bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
        #expect(PostingIdentity.username.canPost(during: night))
        #expect(PostingIdentity.unknown.canPost(during: night))
        #expect(!PostingIdentity.noUsername.canPost(during: night))
        #expect(!PostingIdentity.username.canPost(during: nil))
        night.incognito = true
        #expect(!PostingIdentity.username.canPost(during: night))
    }

    @Test func aChoiceIsPresentedUntilTheBindingIsSetToFalse() {
        var chosen: String? = "leo"
        let presented = Binding(get: { chosen }, set: { chosen = $0 }).isPresent()
        #expect(presented.wrappedValue)
        presented.wrappedValue = true
        #expect(chosen == "leo")
        presented.wrappedValue = false
        #expect(chosen == nil)
        #expect(!presented.wrappedValue)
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

    @Test func theTrackingPromptComesASecondAfterTheTabsUnlessTheyGoFirst() async {
        let clock = ManualClock()
        let prompt = Heard()
        let shown = Task { await ConsentTiming.pass(true, on: clock) { prompt.answers.append($0) } }
        #expect(await settle(until: { clock.sleeping == 1 }))
        #expect(prompt.answers.isEmpty)
        clock.advance(by: .seconds(1))
        await shown.value
        #expect(prompt.answers == [true])

        // A sign-out inside that second: the late yes never follows its no.
        let late = Task { await ConsentTiming.pass(true, on: clock) { prompt.answers.append($0) } }
        #expect(await settle(until: { clock.sleeping == 1 }))
        late.cancel()
        await ConsentTiming.pass(false, on: clock) { prompt.answers.append($0) }
        await late.value
        #expect(prompt.answers == [true, false])
    }

    @Test func aTapOnCheckYourEmailWaitsForTheCallStillOut() async {
        let clock = ManualClock()
        let call = Heard()
        let wait = Task { await EmailVerificationWait.untilLanded(on: clock) { call.isOut } }
        #expect(await settle(until: { clock.sleeping == 1 }))
        call.isOut = false
        clock.advance(by: .milliseconds(200))
        let landed = await wait.value
        #expect(landed)
    }

    /// The screen then says the tap failed, rather than dropping it without a word.
    @Test func aCallThatNeverLandsIsGivenUpAfterTenSeconds() async {
        let clock = ManualClock()
        let wait = Task { await EmailVerificationWait.untilLanded(on: clock) { true } }
        for _ in 0..<50 {
            #expect(await settle(until: { clock.sleeping == 1 }))
            clock.advance(by: .milliseconds(200))
        }
        await settle()
        #expect(clock.sleeping == 0)
        // Ends the wait if it went on past ten seconds, so the test fails instead of hanging.
        wait.cancel()
        let landed = await wait.value
        #expect(!landed)
    }

    @Test func theTrackingPromptAsksOnlyWhenEverythingAllows() {
        func ask(notDetermined: Bool = true, active: Bool = true, allowed: Bool = true, asked: Bool = false) -> Bool {
            TrackingPermission.shouldAsk(notDetermined: notDetermined, appActive: active,
                                         promptsAllowed: allowed, alreadyAsked: asked)
        }
        #expect(ask())
        #expect(!ask(notDetermined: false))
        #expect(!ask(active: false))
        #expect(!ask(allowed: false))
        #expect(!ask(asked: true))
    }

    @Test func verificationResendCountsDownInWholeSeconds() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ResendCountdown.seconds(until: now.addingTimeInterval(29.2), now: now) == 30)
        #expect(ResendCountdown.seconds(until: now.addingTimeInterval(1), now: now) == 1)
        #expect(ResendCountdown.seconds(until: now, now: now) == 0)
        #expect(ResendCountdown.seconds(until: now.addingTimeInterval(-5), now: now) == 0)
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

    @Test func aTappedCheckInDoesNotWaitForTheFeedUnderIt() {
        var tapped = launch(profileLoaded: false, feedAnswered: false)
        #expect(!tapped.isReady)
        tapped.checkInPending = true
        #expect(tapped.isReady)
        // Still not before it's known who is signed in and that they are set up.
        var early = launch(sessionKnown: false, signedIn: false)
        early.checkInPending = true
        #expect(!early.isReady)
        var restoring = launch(onboardingComplete: false, restoringProfile: true)
        restoring.checkInPending = true
        #expect(!restoring.isReady)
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

    // MARK: - The activity bell

    /// `offset` seconds after 1_800_000_000 (2027-01-15 08:00 UTC).
    private func activityTime(_ offset: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + offset)
    }

    /// The photo the activity rows are about, on `owner`'s night that started at `startedAt`.
    private func activityPhoto(owner: String = "me-uid", ownerName: String = "me",
                               startedAt: Int64 = 1_800_000_000_000, thumbURL: URL? = nil) -> ActivityPhoto {
        ActivityPhoto(owner: owner, ownerName: ownerName, startedAt: startedAt,
                      photoId: "AbCdEfGhIjKlMnOpQrSt", thumbURL: thumbURL, preview: nil)
    }

    private func activityProfile(_ username: String) -> FriendProfile {
        FriendProfile(uid: "\(username)-uid", username: username, photoURL: nil, avatarColor: "")
    }

    /// A row as `functions/activity.js` writes it: about beto's photo, and by sofi unless
    /// it is a reaction row. `changes` replaces fields.
    private func serverActivityRow(_ kind: String, _ changes: [String: Any] = [:]) -> [String: Any] {
        var row: [String: Any] = [
            "kind": kind,
            "at": 1_800_000_060_000,
            "opened": false,
            "thread": "beto-uid_1800000000000_AbCdEfGhIjKlMnOpQrSt",
            "owner": "beto-uid",
            "owner_name": "beto",
            "started_at": 1_800_000_000_000,
            "photo_id": "AbCdEfGhIjKlMnOpQrSt",
            "thumb_url": "https://example.com/feed.jpg",
            "preview": NSNull()
        ]
        if kind != "reaction" {
            row["from"] = "sofi-uid"
            row["from_name"] = "sofi"
            row["comment_id"] = "k1"
            row["text"] = "nice pic"
        }
        for (key, value) in changes { row[key] = value }
        return row
    }

    @Test func activityItemParsesEachKind() throws {
        let reaction = try #require(ActivityItem.parse(serverActivityRow("reaction", [
            "reactors": [
                ["uid": "lu-uid", "username": "lu", "emoji": "water"],
                ["uid": "ana-uid", "username": "ana", "emoji": "beer"],
                ["uid": "old-uid", "username": "old", "emoji": "fire"]
            ],
            "count": 4,
            "emojis": ["water": 1, "beer": 2, "fire": 1],
            "preview": "AAEC"
        ]), id: "r_beto-uid_1800000000000_AbCdEfGhIjKlMnOpQrSt"))
        #expect(reaction.id == "r_beto-uid_1800000000000_AbCdEfGhIjKlMnOpQrSt")
        #expect(reaction.kind == .reaction)
        #expect(reaction.at == activityTime(60))
        #expect(!reaction.opened)
        #expect(reaction.from == nil)
        #expect(reaction.fromName == nil)
        #expect(reaction.reactors == [
            ActivityReactor(uid: "lu-uid", username: "lu", reaction: .water),
            ActivityReactor(uid: "ana-uid", username: "ana", reaction: .beer),
            ActivityReactor(uid: "old-uid", username: "old", reaction: nil)
        ])
        #expect(reaction.count == 4)
        // Beer before water, whatever order the map came in; a key from the old emoji set is ignored.
        #expect(reaction.reactions == [.beer, .water])
        #expect(reaction.photo == ActivityPhoto(
            owner: "beto-uid", ownerName: "beto", startedAt: 1_800_000_000_000, photoId: "AbCdEfGhIjKlMnOpQrSt",
            thumbURL: URL(string: "https://example.com/feed.jpg"), preview: Data([0, 1, 2])))
        #expect(reaction.photo?.key == NightKey(owner: "beto-uid", startedAt: 1_800_000_000_000,
                                                photoId: "AbCdEfGhIjKlMnOpQrSt"))
        // Its night's `FeedItem.id`, which decides whether the photo still shows.
        #expect(reaction.photo?.nightId == "beto-uid_1800000000000")

        let comment = try #require(ActivityItem.parse(serverActivityRow("comment", ["opened": true]), id: "c_k1"))
        #expect(comment.kind == .comment)
        #expect(comment.opened)
        #expect(comment.from == "sofi-uid")
        #expect(comment.fromName == "sofi")
        #expect(comment.commentId == "k1")
        #expect(comment.text == "nice pic")
        #expect(comment.photo?.ownerName == "beto")
        #expect(comment.photo?.preview == nil)
        #expect(comment.reactors.isEmpty)
        #expect(comment.count == 0)
        #expect(comment.reactions.isEmpty)

        // Whatever kind of number Firestore hands back.
        let reply = try #require(ActivityItem.parse(serverActivityRow("reply", ["at": Double(1_800_000_120_000)]),
                                                    id: "c_k2"))
        #expect(reply.kind == .reply)
        #expect(reply.at == activityTime(120))
        #expect(ActivityItem.parse(serverActivityRow("mention"), id: "c_k3")?.kind == .mention)

        // A thumbnail only over https; the row still shows without one.
        let http = try #require(ActivityItem.parse(serverActivityRow("comment", ["thumb_url": "http://example.com/feed.jpg"]),
                                                   id: "c_k4"))
        #expect(http.photo != nil)
        #expect(http.photo?.thumbURL == nil)

        let accepted = try #require(ActivityItem.parse([
            "kind": "accepted", "at": 1_800_000_060_000, "opened": false,
            "from": "ana-uid", "from_name": "ana"
        ], id: "a_ana-uid"))
        #expect(accepted.kind == .accepted)
        #expect(accepted.from == "ana-uid")
        #expect(accepted.fromName == "ana")
        #expect(accepted.photo == nil)

        // The one whose request I accepted, and a friend who started a night.
        let friends = try #require(ActivityItem.parse([
            "kind": "friends", "at": 1_800_000_060_000, "opened": true, "from": "ana-uid", "from_name": "ana"
        ], id: "f_ana-uid"))
        #expect(friends.kind == .friends)
        #expect(friends.opened)
        #expect(friends.night == nil)
        let night = try #require(ActivityItem.parse([
            "kind": "night", "at": 1_800_000_060_000, "opened": false, "from": "ana-uid", "from_name": "ana",
            "started_at": 1_800_000_000_000
        ], id: "n_ana-uid_1800000000000"))
        #expect(night.night == NightKey(owner: "ana-uid", startedAt: 1_800_000_000_000))
        #expect(night.photo == nil)
    }

    @Test func activityItemWithoutPhotoOrSenderIsDropped() {
        func parsed(_ row: [String: Any]) -> ActivityItem? { ActivityItem.parse(row, id: "x") }
        func dropping(_ key: String, from kind: String) -> [String: Any] {
            var row = serverActivityRow(kind)
            row[key] = nil
            return row
        }
        // A kind this version doesn't know, or none.
        #expect(parsed(serverActivityRow("started")) == nil)
        #expect(parsed(dropping("kind", from: "comment")) == nil)
        // No time to place it by.
        #expect(parsed(dropping("at", from: "comment")) == nil)
        // A photo row needs its owner, its night's start and a photo id of letters and digits.
        for kind in ["reaction", "comment", "reply", "mention"] {
            #expect(parsed(serverActivityRow(kind)) != nil)
            #expect(parsed(dropping("owner", from: kind)) == nil)
            #expect(parsed(dropping("started_at", from: kind)) == nil)
            #expect(parsed(dropping("photo_id", from: kind)) == nil)
            #expect(parsed(serverActivityRow(kind, ["owner": "a/b"])) == nil)
            #expect(parsed(serverActivityRow(kind, ["started_at": "1800000000000"])) == nil)
            #expect(parsed(serverActivityRow(kind, ["photo_id": "Ab_Cd"])) == nil)
            #expect(parsed(serverActivityRow(kind, ["photo_id": ""])) == nil)
        }
        // Every row but a reaction says who did it; a comment, reply or mention says what.
        for kind in ["comment", "reply", "mention"] {
            #expect(parsed(dropping("from", from: kind)) == nil)
            #expect(parsed(dropping("from_name", from: kind)) == nil)
            // Its night expired, and its words went with it.
            #expect(parsed(dropping("text", from: kind)) != nil)
        }
        let accepted: [String: Any] = ["kind": "accepted", "at": 1_800_000_060_000,
                                       "from": "ana-uid", "from_name": "ana"]
        #expect(parsed(accepted) != nil)
        var nameless = accepted
        nameless["from_name"] = nil
        #expect(parsed(nameless) == nil)
        var nobody = accepted
        nobody["from"] = nil
        #expect(parsed(nobody) == nil)
        // A friend's night without its start can't be found again.
        #expect(parsed(accepted.merging(["kind": "night"]) { $1 }) == nil)
    }

    @Test func activityRowsAreNewestFirstWithRequestsMixedIn() {
        let comment = ActivityItem(id: "c_k1", kind: .comment, at: activityTime(300), opened: false,
                                   from: "caro-uid", fromName: "caro", photo: activityPhoto(),
                                   commentId: "k1", text: "nice pic")
        let accepted = ActivityItem(id: "a_ana-uid", kind: .accepted, at: activityTime(300), opened: true,
                                    from: "ana-uid", fromName: "ana")
        let reaction = ActivityItem(id: "r_me-uid_1800000000000_AbCdEfGhIjKlMnOpQrSt", kind: .reaction,
                                    at: activityTime(100), opened: false, photo: activityPhoto(),
                                    reactors: [ActivityReactor(uid: "lu-uid", username: "lu", reaction: .beer)],
                                    count: 1, reactions: [.beer])
        let mike = PendingRequest(profile: activityProfile("mike"), createdAt: activityTime(200))
        // Accepted on the open list: no longer pending, it stays until the list closes.
        let lu = PendingRequest(profile: activityProfile("lu"), createdAt: activityTime(50))
        let rows = ActivityFeed.rows(items: [reaction, comment, accepted], requests: [mike], kept: [mike, lu],
                                     visibleNights: nil, blocked: [])
        // Newest first, a request by when it was sent; a tie goes by id.
        #expect(rows == [
            .item(accepted),
            .item(comment),
            .request(mike, accepted: false),
            .item(reaction),
            .request(lu, accepted: true)
        ])
        #expect(rows.map(\.id) == ["a_ana-uid", "c_k1", "q_mike-uid",
                                   "r_me-uid_1800000000000_AbCdEfGhIjKlMnOpQrSt", "q_lu-uid"])
        #expect(rows.map(\.at) == [activityTime(300), activityTime(300), activityTime(200),
                                   activityTime(100), activityTime(50)])
    }

    @Test func activityRowsLoseThePhotoOfANightNoLongerShownAndHideBlockedPeople() throws {
        func comment(_ id: String, by uid: String, on photo: ActivityPhoto, at offset: TimeInterval) -> ActivityItem {
            ActivityItem(id: id, kind: .comment, at: activityTime(offset), opened: false, from: uid,
                         fromName: "someone", photo: photo, commentId: id, text: "hi")
        }
        let thumb = try #require(URL(string: "https://example.com/thumb.jpg"))
        let mine = activityPhoto(thumbURL: thumb)
        let anas = activityPhoto(owner: "ana-uid", ownerName: "ana")
        let ended = activityPhoto(startedAt: 1_700_000_000_000, thumbURL: thumb)
        let zeds = activityPhoto(owner: "zed-uid", ownerName: "zed")
        let items = [
            comment("c_1", by: "caro-uid", on: mine, at: 60),
            comment("c_2", by: "sofi-uid", on: anas, at: 50),
            // A night the feed no longer shows: its row stays, without its photo.
            comment("c_3", by: "caro-uid", on: ended, at: 40),
            // Someone I blocked, as the author or as the photo's owner.
            comment("c_4", by: "zed-uid", on: mine, at: 30),
            comment("c_5", by: "sofi-uid", on: zeds, at: 20),
            ActivityItem(id: "a_zed-uid", kind: .accepted, at: activityTime(10), opened: false,
                         from: "zed-uid", fromName: "zed"),
            ActivityItem(id: "a_ana-uid", kind: .accepted, at: activityTime(5), opened: false,
                         from: "ana-uid", fromName: "ana")
        ]
        let zedAsks = PendingRequest(profile: activityProfile("zed"), createdAt: activityTime(1))
        let nights: Set<String> = ["me-uid_1800000000000", "ana-uid_1800000000000", "zed-uid_1800000000000"]
        let shown = ActivityFeed.rows(items: items, requests: [zedAsks], kept: [],
                                      visibleNights: nights, blocked: ["zed-uid"])
        #expect(shown.map(\.id) == ["c_1", "c_2", "c_3", "a_ana-uid"])
        guard case .item(let kept) = shown[0], case .item(let gone) = shown[2] else {
            Issue.record("Not the comments' rows")
            return
        }
        #expect(kept.photo?.thumbURL != nil)
        #expect(gone.photo?.thumbURL == nil)
        #expect(gone.photo?.preview == nil)
        #expect(gone.photo?.key == ended.key)
        #expect(kept.text == "hi")
        #expect(gone.text == nil)
        #expect(ActivityText.plain(shown[2]) == "someone commented on your photo.")
        // Until the nights are known every photo stays; blocks still hide.
        let early = ActivityFeed.rows(items: items, requests: [], kept: [zedAsks],
                                      visibleNights: nil, blocked: ["zed-uid"])
        #expect(early.map(\.id) == ["c_1", "c_2", "c_3", "a_ana-uid"])
        guard case .item(let unknown) = early[2] else { return }
        #expect(unknown.photo?.thumbURL != nil)
    }

    @Test func blockedReactorLeavesTheGroupedRow() {
        let beto = ActivityReactor(uid: "beto-uid", username: "beto", reaction: .beer)
        let lu = ActivityReactor(uid: "lu-uid", username: "lu", reaction: .water)
        func reactionRow(_ reactors: [ActivityReactor], count: Int,
                         reactions: [Reaction] = [.beer, .water]) -> ActivityItem {
            ActivityItem(id: "r_me-uid_1800000000000_AbCdEfGhIjKlMnOpQrSt", kind: .reaction,
                         at: activityTime(60), opened: false, photo: activityPhoto(),
                         reactors: reactors, count: count, reactions: reactions)
        }
        func shown(_ item: ActivityItem, blocked: Set<String>) -> [ActivityRow] {
            ActivityFeed.rows(items: [item], requests: [], kept: [], visibleNights: nil, blocked: blocked)
        }
        // Five people reacted, beto and lu the newest two. I just blocked beto and the
        // server hasn't redone the row yet: he leaves the names and the count.
        let five = reactionRow([beto, lu], count: 5)
        let withoutBeto = shown(five, blocked: ["beto-uid"])
        #expect(withoutBeto == [.item(reactionRow([lu], count: 4))])
        #expect(withoutBeto.map { ActivityText.plain($0) } == ["lu and 3 others reacted 🍻💧 to your photo."])
        // Nobody left to name: no row.
        #expect(shown(five, blocked: ["beto-uid", "lu-uid"]).isEmpty)
        #expect(shown(reactionRow([ActivityReactor(uid: "x-uid", username: "", reaction: .beer)], count: 1),
                      blocked: []).isEmpty)
        // When the row named everyone, the blocked person's emoji goes too.
        #expect(shown(reactionRow([beto, lu], count: 2), blocked: ["beto-uid"])
                == [.item(reactionRow([lu], count: 1, reactions: [.water]))])
        // Nobody blocked: the row as the server wrote it.
        #expect(shown(five, blocked: []) == [.item(five)])
    }

    @Test func unseenNeedsUnopenedAndNewerThanSeenAt() {
        let seenAt = activityTime(0)
        func item(_ id: String, at offset: TimeInterval, opened: Bool = false) -> ActivityRow {
            .item(ActivityItem(id: id, kind: .accepted, at: activityTime(offset), opened: opened,
                               from: "\(id)-uid", fromName: id))
        }
        func request(_ name: String, at offset: TimeInterval, accepted: Bool = false) -> ActivityRow {
            .request(PendingRequest(profile: activityProfile(name), createdAt: activityTime(offset)),
                     accepted: accepted)
        }
        let newer = item("a1", at: 1)
        let atSeenAt = item("a2", at: 0)
        let openedNewer = item("a3", at: 10, opened: true)
        let older = item("a4", at: -100)
        let newRequest = request("mike", at: 5)
        let oldRequest = request("lu", at: -5)
        let acceptedHere = request("ana", at: 5, accepted: true)

        // Unopened and newer than seen_at; exactly at seen_at is seen.
        #expect(ActivityFeed.isUnseen(newer, seenAt: seenAt))
        #expect(!ActivityFeed.isUnseen(atSeenAt, seenAt: seenAt))
        #expect(!ActivityFeed.isUnseen(openedNewer, seenAt: seenAt))
        #expect(!ActivityFeed.isUnseen(older, seenAt: seenAt))
        #expect(ActivityFeed.isUnseen(newRequest, seenAt: seenAt))
        #expect(!ActivityFeed.isUnseen(request("sol", at: 0), seenAt: seenAt))
        #expect(!ActivityFeed.isUnseen(oldRequest, seenAt: seenAt))
        #expect(!ActivityFeed.isUnseen(acceptedHere, seenAt: seenAt))
        // Never opened the bell: every unopened row and every pending request.
        #expect(ActivityFeed.isUnseen(older, seenAt: nil))
        #expect(ActivityFeed.isUnseen(oldRequest, seenAt: nil))
        #expect(!ActivityFeed.isUnseen(openedNewer, seenAt: nil))
        #expect(!ActivityFeed.isUnseen(acceptedHere, seenAt: nil))

        let rows = [newer, atSeenAt, openedNewer, older, newRequest, oldRequest, acceptedHere]
        #expect(ActivityFeed.unseenCount(rows, seenAt: seenAt, loaded: true, viewing: false) == 2)
        #expect(ActivityFeed.unseenCount(rows, seenAt: nil, loaded: true, viewing: false) == 5)
        // 0 before both listeners have answered, never an inflated number; 0 while the list is open.
        #expect(ActivityFeed.unseenCount(rows, seenAt: nil, loaded: false, viewing: false) == 0)
        #expect(ActivityFeed.unseenCount(rows, seenAt: nil, loaded: true, viewing: true) == 0)
    }

    @Test func newSectionKeepsWhatWasUnseenOnOpening() {
        let since = activityTime(0)
        func comment(_ id: String, at offset: TimeInterval, opened: Bool = false) -> ActivityItem {
            ActivityItem(id: id, kind: .comment, at: activityTime(offset), opened: opened, from: "caro-uid",
                         fromName: "caro", photo: activityPhoto(), commentId: id, text: "hi")
        }
        let mike = PendingRequest(profile: activityProfile("mike"), createdAt: activityTime(5))
        func rows(_ items: [ActivityItem]) -> [ActivityRow] {
            ActivityFeed.rows(items: items, requests: [mike], kept: [], visibleNights: nil, blocked: [])
        }
        let atOpening = [comment("c_new", at: 10), comment("c_old", at: -10), comment("c_read", at: 20, opened: true)]
        // Opening the bell: what came since the last time and wasn't opened is new.
        let opening = ActivityFeed.newIds(rows(atOpening), since: since, previous: [])
        #expect(opening == ["c_new", "q_mike-uid"])
        // Opening that row from the list keeps it in New; one arriving meanwhile joins it.
        let later = [comment("c_new", at: 10, opened: true), comment("c_old", at: -10),
                     comment("c_read", at: 20, opened: true), comment("c_live", at: 30)]
        let ids = ActivityFeed.newIds(rows(later), since: since, previous: opening)
        #expect(ids == ["c_new", "q_mike-uid", "c_live"])
        let sections = ActivityFeed.split(rows(later), newIds: ids)
        #expect(sections.new.map(\.id) == ["c_live", "c_new", "q_mike-uid"])
        #expect(sections.earlier.map(\.id) == ["c_read", "c_old"])
        // Never opened the bell before: everything unopened is new.
        #expect(ActivityFeed.newIds(rows(atOpening), since: nil, previous: []) == ["c_new", "c_old", "q_mike-uid"])
    }

    @Test func activityBadgeTopsOutAt99Plus() {
        #expect(ActivityFeed.badgeText(1) == "1")
        #expect(ActivityFeed.badgeText(99) == "99")
        #expect(ActivityFeed.badgeText(100) == "99+")
        #expect(ActivityFeed.badgeText(250) == "99+")
        #expect(ActivityText.bellLabel(0) == "Activity")
        #expect(ActivityText.bellLabel(3) == "Activity, 3 new")
    }

    @Test func activityTextReadsLikeTheDesign() {
        func reaction(_ names: [String], count: Int, _ reactions: [Reaction]) -> ActivityRow {
            .item(ActivityItem(id: "r_1", kind: .reaction, at: activityTime(0), opened: false,
                               photo: activityPhoto(),
                               reactors: names.map { ActivityReactor(uid: "\($0)-uid", username: $0, reaction: .beer) },
                               count: count, reactions: reactions))
        }
        func said(_ kind: ActivityKind, by name: String, onPhotoOf owner: String) -> ActivityRow {
            .item(ActivityItem(id: "c_1", kind: kind, at: activityTime(0), opened: false,
                               from: "\(name)-uid", fromName: name,
                               photo: activityPhoto(owner: "\(owner)-uid", ownerName: owner),
                               commentId: "1", text: "nice pic"))
        }
        let request = ActivityRow.request(PendingRequest(profile: activityProfile("mike"), createdAt: activityTime(0)),
                                          accepted: false)
        let accepted = ActivityRow.item(ActivityItem(id: "a_ana-uid", kind: .accepted, at: activityTime(0),
                                                     opened: false, from: "ana-uid", fromName: "ana"))

        #expect(ActivityText.plain(reaction(["beto"], count: 1, [.beer])) == "beto reacted 🍻 to your photo.")
        #expect(ActivityText.plain(reaction(["beto", "lu"], count: 2, [.beer, .water]))
                == "beto and lu reacted 🍻💧 to your photo.")
        #expect(ActivityText.plain(reaction(["beto", "lu", "ana"], count: 3, [.beer]))
                == "beto, lu and ana reacted 🍻 to your photo.")
        #expect(ActivityText.plain(reaction(["beto", "lu", "ana"], count: 5, [.beer]))
                == "beto, lu and 3 others reacted 🍻 to your photo.")
        #expect(ActivityText.plain(said(.comment, by: "caro", onPhotoOf: "me")) == "caro commented: \"nice pic\"")
        #expect(ActivityText.plain(said(.reply, by: "sofi", onPhotoOf: "beto"))
                == "sofi also commented on beto's photo: \"nice pic\"")
        #expect(ActivityText.plain(said(.reply, by: "beto", onPhotoOf: "beto"))
                == "beto replied on their photo: \"nice pic\"")
        #expect(ActivityText.plain(said(.mention, by: "diego", onPhotoOf: "ana"))
                == "diego mentioned you on ana's photo: \"nice pic\"")
        #expect(ActivityText.plain(said(.mention, by: "ana", onPhotoOf: "ana"))
                == "ana mentioned you on their photo: \"nice pic\"")
        #expect(ActivityText.plain(request) == "mike sent you a friend request.")
        #expect(ActivityText.plain(accepted) == "ana accepted your friend request.")
        // Once its night expired, a row only says who did something.
        func gone(_ kind: ActivityKind, by uid: String) -> String {
            ActivityText.plain(.item(ActivityItem(id: "c_1", kind: kind, at: activityTime(0), opened: true, from: uid,
                                                  fromName: "ana", photo: activityPhoto(owner: "ana-uid", ownerName: "ana"))))
        }
        #expect(gone(.reply, by: "ana-uid") == "ana replied on their photo.")
        #expect(gone(.reply, by: "lu-uid") == "ana also commented on ana's photo.")
        #expect(gone(.mention, by: "ana-uid") == "ana mentioned you on their photo.")
        #expect(gone(.mention, by: "lu-uid") == "ana mentioned you on ana's photo.")
        // Answered on the open list, and as the server keeps it after: the same words.
        let friends = ActivityRow.item(ActivityItem(id: "f_mike-uid", kind: .friends, at: activityTime(0),
                                                    opened: true, from: "mike-uid", fromName: "mike"))
        let answered = ActivityRow.request(PendingRequest(profile: activityProfile("mike"), createdAt: activityTime(0)),
                                           accepted: true)
        #expect(ActivityText.plain(friends) == "You and mike are now friends.")
        #expect(ActivityText.parts(answered) == ActivityText.parts(friends))
        #expect(ActivityText.plain(.item(ActivityItem(id: "n_1", kind: .night, at: activityTime(0), opened: false,
                                                      from: "ana-uid", fromName: "ana"))) == "ana started a night.")
        #expect(ActivityText.plain(.item(ActivityItem(id: "k_1", kind: .contact, at: activityTime(0), opened: false,
                                                      from: "ana-uid", fromName: "ana"))) == "ana is on Tracksip. Add them as a friend.")
        #expect(ActivityText.plain(.moment(NightMoment(kind: .hundredDays, eventId: "friday", at: activityTime(0),
                                                       photos: 14, drinks: 6)))
                == "On this day, 100 days ago. 14 photos and 6 drinks.")

        // Names are parts of their own, which the row sets in bold.
        #expect(ActivityText.parts(reaction(["beto", "lu", "ana"], count: 5, [.beer])) == [
            .name("beto"), .text(", "), .name("lu"), .text(" and 3 others reacted 🍻 to your photo.")
        ])
        #expect(ActivityText.parts(said(.reply, by: "sofi", onPhotoOf: "beto")) == [
            .name("sofi"), .text(" also commented on "), .name("beto"), .text("'s photo: \"nice pic\"")
        ])
        #expect(ActivityText.parts(request) == [.name("mike"), .text(" sent you a friend request.")])

        // A row missing a piece still reads: no emoji counts, or no owner's name.
        #expect(ActivityText.plain(reaction(["beto"], count: 1, [])) == "beto reacted to your photo.")
        #expect(ActivityText.plain(said(.reply, by: "sofi", onPhotoOf: ""))
                == "sofi also commented on a photo: \"nice pic\"")

        #expect(ActivityText.photoTitle(ownerName: "ana", isMine: false) == "@ana's photo")
        #expect(ActivityText.photoTitle(ownerName: "ana", isMine: true) == "Your photo")
        #expect(ActivityText.photoTitle(ownerName: "", isMine: false) == "Photo")
    }

    @Test func activityQuoteFlattensLineBreaks() {
        #expect(ActivityText.quote("a\n\nb  c") == "\"a b c\"")
        #expect(ActivityText.quote("  hi\r\nthere\t\n") == "\"hi there\"")
        // 200 characters are never cut here: the row's line limit does that.
        let long = String(repeating: "ha ", count: 66) + "ha"
        #expect(long.count == 200)
        #expect(ActivityText.quote(long) == "\"\(long)\"")
        let row = ActivityRow.item(ActivityItem(id: "c_1", kind: .comment, at: activityTime(0), opened: false,
                                                from: "caro-uid", fromName: "caro", photo: activityPhoto(),
                                                commentId: "1", text: "first line\n\nsecond line"))
        #expect(ActivityText.plain(row) == "caro commented: \"first line second line\"")
    }

    @Test func activityTimesAreShort() {
        #expect(ActivityText.ago(0) == "now")
        #expect(ActivityText.ago(59) == "now")
        // A clock a little ahead.
        #expect(ActivityText.ago(-30) == "now")
        #expect(ActivityText.ago(60) == "1m")
        #expect(ActivityText.ago(150) == "2m")
        #expect(ActivityText.ago(3599) == "59m")
        #expect(ActivityText.ago(3600) == "1h")
        #expect(ActivityText.ago(86_399) == "23h")
        #expect(ActivityText.ago(3 * 86_400) == "3d")
        #expect(ActivityText.ago(7 * 86_400 - 1) == "6d")
        #expect(ActivityText.ago(14 * 86_400) == "2w")
        // Bad data never traps.
        #expect(ActivityText.ago(.nan) == "now")
        #expect(ActivityText.ago(.infinity).hasSuffix("w"))
        #expect(ActivityText.ago(1e300).hasSuffix("w"))
    }

    @Test func pendingRequestsKeepTheirDates() {
        let lu = activityProfile("lu")
        let mike = activityProfile("mike")
        let old = activityProfile("old")
        let requests = ActivityFeed.pendingRequests(profiles: [lu, mike, old],
                                                    dates: ["mike-uid": activityTime(5), "lu-uid": activityTime(-5)])
        #expect(requests == [
            PendingRequest(profile: lu, createdAt: activityTime(-5)),
            PendingRequest(profile: mike, createdAt: activityTime(5)),
            // No `created_at` read: still listed, at the bottom.
            PendingRequest(profile: old, createdAt: .distantPast)
        ])
        // Never counted as new, as the server's count leaves it out too.
        #expect(!ActivityFeed.isUnseen(.request(PendingRequest(profile: old, createdAt: .distantPast), accepted: false),
                                       seenAt: nil))
    }

    @Test func requestRowIsFoundByUsername() {
        let mike = PendingRequest(profile: activityProfile("mike"), createdAt: activityTime(5))
        let beto = PendingRequest(profile: activityProfile("Beto"), createdAt: activityTime(1))
        // Accepted on the open list: still a request row, saying "You and lu are now friends."
        let lu = PendingRequest(profile: activityProfile("lu"), createdAt: activityTime(3))
        let ana = ActivityItem(id: "a_ana-uid", kind: .accepted, at: activityTime(10), opened: false,
                               from: "ana-uid", fromName: "ana")
        let rows = ActivityFeed.rows(items: [ana], requests: [mike, beto], kept: [lu],
                                     visibleNights: nil, blocked: [])
        #expect(rows.map(\.id) == ["a_ana-uid", "q_mike-uid", "q_lu-uid", "q_Beto-uid"])
        #expect(ActivityFeed.requestRowId(in: rows, username: "mike") == "q_mike-uid")
        // Whatever the case of either name.
        #expect(ActivityFeed.requestRowId(in: rows, username: "MIKE") == "q_mike-uid")
        #expect(ActivityFeed.requestRowId(in: rows, username: "beto") == "q_Beto-uid")
        #expect(ActivityFeed.requestRowId(in: rows, username: "Lu") == "q_lu-uid")
        // Only a request row: ana accepting mine is no request of hers.
        #expect(ActivityFeed.requestRowId(in: rows, username: "ana") == nil)
        #expect(ActivityFeed.requestRowId(in: rows, username: "zed") == nil)
        #expect(ActivityFeed.requestRowId(in: rows, username: "") == nil)
        #expect(ActivityFeed.requestRowId(in: [], username: "mike") == nil)
    }

    @Test func acceptedRequestStaysUntilTheScreenCloses() throws {
        let mike = PendingRequest(profile: activityProfile("mike"), createdAt: activityTime(5))
        // Accepted on the open list: no longer pending, but kept until the list closes.
        let open = ActivityFeed.rows(items: [], requests: [], kept: [mike], visibleNights: nil, blocked: [])
        #expect(open == [.request(mike, accepted: true)])
        let row = try #require(open.first)
        #expect(row.id == "q_mike-uid")
        // It says "You and mike are now friends." and never counts as unseen, whenever the bell was last opened.
        #expect(!ActivityFeed.isUnseen(row, seenAt: nil))
        #expect(!ActivityFeed.isUnseen(row, seenAt: activityTime(0)))
        #expect(ActivityFeed.unseenCount(open, seenAt: nil, loaded: true, viewing: false) == 0)
        // A request push can still land on it.
        #expect(ActivityFeed.requestRowId(in: open, username: "mike") == "q_mike-uid")
        // The server's own row about it waits for the list to close, and then takes its place.
        let friends = ActivityItem(id: "f_mike-uid", kind: .friends, at: activityTime(9), opened: true,
                                   from: "mike-uid", fromName: "mike")
        #expect(ActivityFeed.rows(items: [friends], requests: [], kept: [mike], visibleNights: nil, blocked: []) == open)
        #expect(ActivityFeed.rows(items: [friends], requests: [], kept: [], visibleNights: nil, blocked: [])
                == [.item(friends)])
    }

    @Test func activityTimesAreSpokenInWords() {
        #expect(ActivityText.spokenAgo(0) == "just now")
        #expect(ActivityText.spokenAgo(59) == "just now")
        // A clock a little ahead.
        #expect(ActivityText.spokenAgo(-30) == "just now")
        #expect(ActivityText.spokenAgo(60) == "1 minute ago")
        #expect(ActivityText.spokenAgo(150) == "2 minutes ago")
        #expect(ActivityText.spokenAgo(3600) == "1 hour ago")
        #expect(ActivityText.spokenAgo(86_399) == "23 hours ago")
        #expect(ActivityText.spokenAgo(86_400) == "1 day ago")
        #expect(ActivityText.spokenAgo(3 * 86_400) == "3 days ago")
        #expect(ActivityText.spokenAgo(7 * 86_400) == "1 week ago")
        #expect(ActivityText.spokenAgo(14 * 86_400) == "2 weeks ago")
        // The same buckets as the short time on screen: "2h" is "2 hours ago".
        let intervals: [TimeInterval] = [0, 90, 7200, 2 * 86_400, 21 * 86_400]
        for interval in intervals {
            let short = ActivityText.ago(interval)
            let expected = short == "now" ? "just now" : String(short.dropLast()) + " "
            #expect(ActivityText.spokenAgo(interval).hasPrefix(expected))
        }
        // Bad data never traps.
        #expect(ActivityText.spokenAgo(.nan) == "just now")
        #expect(ActivityText.spokenAgo(.infinity).hasSuffix(" weeks ago"))
    }
}
