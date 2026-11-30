//
//  SocialHubTests.swift
//  siptrackTests
//

import Testing
import Foundation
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

    // MARK: - Hub post control

    @Test func hubShowsTheCameraWhileANightRunsAndStartANightOtherwise() {
        #expect(HubPostControlState.for(nightRunning: true) == .camera)
        #expect(HubPostControlState.for(nightRunning: false) == .startNight)
    }

    @Test func hubCameraHintSaysWhenPhotosStayOnThePhone() {
        // Incognito, then no username: nothing posts.
        #expect(HubPostControlState.cameraHint(isIncognito: true, hasUsername: true) == "Photos stay on your phone")
        #expect(HubPostControlState.cameraHint(isIncognito: false, hasUsername: false) == "Photos stay on your phone")
        // A night that posts: no hint.
        #expect(HubPostControlState.cameraHint(isIncognito: false, hasUsername: true).isEmpty)
    }

    @Test func hubCameraCaptionSaysWhyPhotosStayOnThePhone() {
        // Incognito, then no username, then a night that posts: no caption.
        #expect(HubPostControlState.caption(isIncognito: true, hasUsername: true)
                == "Incognito · photos stay on your phone")
        #expect(HubPostControlState.caption(isIncognito: false, hasUsername: false)
                == "Pick a username to post · photos stay on your phone")
        #expect(HubPostControlState.caption(isIncognito: false, hasUsername: true) == nil)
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
}
