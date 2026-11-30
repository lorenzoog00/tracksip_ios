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

    @Test func promptCopyPostsToFriends() {
        let copy = PhotoPrompt.copy(drinkName: "Margarita", incognito: false)
        #expect(copy.title == "Margarita added")
        #expect(copy.message == "Snap the moment? It posts to your friends.")
    }

    @Test func promptCopyInIncognito() {
        let copy = PhotoPrompt.copy(drinkName: "IPA", incognito: true)
        #expect(copy.title == "IPA added")
        #expect(copy.message == "Snap the moment? It stays on your phone.")
    }

    @Test func promptStaysUpTenSeconds() {
        #expect(PhotoPrompt.visibleSeconds == 10)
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

    // MARK: - Hub safety rows

    @Test func driverAtTheWarningLineIsToldNotToDrive() {
        let line = BACCalculator.drivingWarningThreshold(limit: 0.08)
        #expect(HubSafetyRows.showsDriveWarning(drivingMode: true, bac: line, limit: 0.08))
        #expect(HubSafetyRows.showsDriveWarning(drivingMode: true, bac: 0.12, limit: 0.08))
    }

    @Test func noDriveRowBelowTheLineOrWhenNotDriving() {
        let line = BACCalculator.drivingWarningThreshold(limit: 0.08)
        #expect(!HubSafetyRows.showsDriveWarning(drivingMode: true, bac: line - 0.001, limit: 0.08))
        #expect(!HubSafetyRows.showsDriveWarning(drivingMode: false, bac: 0.12, limit: 0.08))
    }

    @Test func zeroToleranceDriverIsWarnedFromTheFirstTrace() {
        #expect(HubSafetyRows.showsDriveWarning(drivingMode: true, bac: BACCalculator.bacFloor, limit: 0))
    }

    @Test func driveCountdownMatchesTheNightScreen() {
        let beta = BACCalculator.eliminationRate(sex: .preferNotToSay)
        let countdown = HubSafetyRows.driveCountdown(bac: 0.12, limit: 0.08, beta: beta)
        #expect(countdown != nil)
        #expect(countdown == DriveCountdown(bac: 0.12, bacLimit: BACCalculator.drivingThreshold(limit: 0.08), beta: beta))
    }

    @Test func noCountdownBetweenTheWarningLineAndTheLimit() {
        let beta = BACCalculator.eliminationRate(sex: .preferNotToSay)
        #expect(HubSafetyRows.driveCountdown(bac: 0.077, limit: 0.08, beta: beta) == nil)
        #expect(HubSafetyRows.driveSpokenLabel(nil) == "Don't drive")
    }

    @Test func driveCountdownText() {
        let countdown = DriveCountdown(hoursRemaining: 1.5)
        #expect(countdown.compactText == "~1h 30m")
        #expect(countdown.spokenText == "1 hour 30 minutes")
        #expect(HubSafetyRows.driveSpokenLabel(countdown) == "Don't drive, about 1 hour 30 minutes until below your limit")
        #expect(DriveCountdown(hoursRemaining: 0.25).compactText == "~15m")
        #expect(DriveCountdown(hoursRemaining: 0.25).spokenText == "15 minutes")
        #expect(DriveCountdown(hoursRemaining: 2).spokenText == "2 hours")
        #expect(DriveCountdown(hoursRemaining: 0).isZero)
    }

    @Test func ceilingRowOnceTheCeilingIsReached() {
        #expect(HubSafetyRows.showsCeiling(target: 0.08, bac: 0.08))
        #expect(!HubSafetyRows.showsCeiling(target: 0.08, bac: 0.079))
        #expect(!HubSafetyRows.showsCeiling(target: nil, bac: 0.2))
    }

    // MARK: - Hub invitation handover

    /// `card` on screen, a Margarita added from its + Drink sheet, and the sheet fully closed.
    private func invitationAfterADrink(card: UUID) -> HubInvitationState<String> {
        var state = HubInvitationState<String>()
        state.cardAppeared(card)
        state.drinkSheetOpened(by: card, sheet: UUID())
        state.drinkLogged("margarita", name: "Margarita", eventId: "n1", entryId: "e1")
        state.drinkSheetClosed(by: card, runningNightId: "n1")
        return state
    }

    @Test func invitationWaitsForItsSheetToClose() {
        let card = UUID()
        var state = HubInvitationState<String>()
        state.cardAppeared(card)
        state.drinkSheetOpened(by: card, sheet: UUID())
        state.drinkLogged("margarita", name: "Margarita", eventId: "n1", entryId: "e1")
        #expect(state.prompt?.id == nil)
        let handed = state.drinkSheetClosed(by: card, runningNightId: "n1")
        #expect(handed?.drink == "margarita")
        #expect(state.prompt?.drinkName == "Margarita")
        #expect(state.prompt?.entryId == "e1")
    }

    @Test func invitationCarriesOnInTheCardThatReplacesItsOwn() {
        let interim = UUID()
        let feed = UUID()
        var state = invitationAfterADrink(card: interim)
        let id = state.prompt?.id
        state.cardDisappeared(interim, runningNightId: "n1")
        state.cardAppeared(feed)
        state.closeIfNoCard()
        #expect(id != nil)
        #expect(state.prompt?.id == id)
    }

    @Test func cardTornDownWithItsSheetHandsTheDrinkOnOnce() {
        let interim = UUID()
        let feed = UUID()
        var state = HubInvitationState<String>()
        state.cardAppeared(interim)
        state.drinkSheetOpened(by: interim, sheet: UUID())
        state.drinkLogged("ipa", name: "IPA", eventId: "n1", entryId: "e2")
        state.cardDisappeared(interim, runningNightId: "n1")
        state.cardAppeared(feed)
        state.closeIfNoCard()
        let id = state.prompt?.id
        #expect(state.prompt?.drinkName == "IPA")
        // The torn-down card's late close neither repeats it nor replaces it.
        let late = state.drinkSheetClosed(by: interim, runningNightId: "n1")
        #expect(late?.drink == nil)
        #expect(state.prompt?.id == id)
    }

    @Test func invitationBuzzesOnceWhicheverCardShowsIt() throws {
        var state = invitationAfterADrink(card: UUID())
        let id = try #require(state.prompt?.id)
        let first = state.shouldBuzz(id)
        let second = state.shouldBuzz(id)
        #expect(first)
        #expect(!second)
    }

    @Test func scrollingTheOnlyCardAwayClosesTheInvitation() {
        let card = UUID()
        var state = invitationAfterADrink(card: card)
        state.cardDisappeared(card, runningNightId: "n1")
        state.closeIfNoCard()
        #expect(state.prompt?.id == nil)
    }

    @Test func noInvitationForANightThatHasEnded() {
        let card = UUID()
        var state = HubInvitationState<String>()
        state.drinkSheetOpened(by: card, sheet: UUID())
        state.drinkLogged("margarita", name: "Margarita", eventId: "n1", entryId: "e1")
        let handed = state.drinkSheetClosed(by: card, runningNightId: nil)
        #expect(handed?.drink == nil)
        #expect(state.prompt?.id == nil)

        var open = invitationAfterADrink(card: card)
        open.nightChanged(to: "n1")
        #expect(open.prompt?.id != nil)
        open.nightChanged(to: nil)
        #expect(open.prompt?.id == nil)
    }

    @Test func newerSheetTakesTheInvitationDown() {
        let card = UUID()
        var state = invitationAfterADrink(card: card)
        state.drinkSheetOpened(by: card, sheet: UUID())
        #expect(state.prompt?.id == nil)
        // Closed without adding anything: no invitation.
        let handed = state.drinkSheetClosed(by: card, runningNightId: "n1")
        #expect(handed?.drink == nil)
        #expect(state.prompt?.id == nil)
    }

    @Test func sheetAppearingAgainKeepsItsDrink() {
        let card = UUID()
        let sheet = UUID()
        var state = HubInvitationState<String>()
        state.drinkSheetOpened(by: card, sheet: sheet)
        state.drinkLogged("margarita", name: "Margarita", eventId: "n1", entryId: "e1")
        state.drinkSheetOpened(by: card, sheet: sheet)
        state.drinkSheetClosed(by: card, runningNightId: "n1")
        #expect(state.prompt?.drinkName == "Margarita")
    }

    @Test func lateCloseFromAGoneCardCantTakeANewerDrink() {
        let gone = UUID()
        let feed = UUID()
        var state = HubInvitationState<String>()
        state.drinkSheetOpened(by: gone, sheet: UUID())
        state.cardDisappeared(gone, runningNightId: "n1")
        state.cardAppeared(feed)
        state.drinkSheetOpened(by: feed, sheet: UUID())
        state.drinkLogged("ipa", name: "IPA", eventId: "n1", entryId: "e3")
        let late = state.drinkSheetClosed(by: gone, runningNightId: "n1")
        #expect(late?.drink == nil)
        #expect(state.prompt?.id == nil)
        let handed = state.drinkSheetClosed(by: feed, runningNightId: "n1")
        #expect(handed?.drink == "ipa")
        #expect(state.prompt?.drinkName == "IPA")
    }

    @Test func closingAnOlderInvitationLeavesTheNewerOne() throws {
        let card = UUID()
        var state = invitationAfterADrink(card: card)
        let older = try #require(state.prompt?.id)
        state.drinkSheetOpened(by: card, sheet: UUID())
        state.drinkLogged("ipa", name: "IPA", eventId: "n1", entryId: "e2")
        state.drinkSheetClosed(by: card, runningNightId: "n1")
        let newer = try #require(state.prompt?.id)
        state.close(older)
        #expect(state.prompt?.id == newer)
        state.close()
        #expect(state.prompt?.id == nil)
    }

    @Test func aSheetWhoseCloseWasLostLeavesNoDrinkForTheNextOne() {
        let card = UUID()
        var state = HubInvitationState<String>()
        state.cardAppeared(card)
        state.drinkSheetOpened(by: card, sheet: UUID())
        state.drinkLogged("margarita", name: "Margarita", eventId: "n1", entryId: "e1")
        // That sheet's close is never reported; the same card puts up a new one, which adds
        // nothing before it closes.
        state.drinkSheetOpened(by: card, sheet: UUID())
        let handed = state.drinkSheetClosed(by: card, runningNightId: "n1")
        #expect(handed?.drink == nil)
        #expect(state.prompt?.id == nil)
    }

    @Test func invitationSaysWhereThePhotoGoesNowNotWhenTheDrinkWasAdded() {
        // Added before a username was picked: the photo would have stayed on the phone.
        let before = HubInvitationCopy.copy(drinkName: "IPA", isIncognito: false, hasUsername: false)
        #expect(before.message == "Snap the moment? It stays on your phone.")
        // The same invitation, drawn again once one is picked, says it posts.
        let after = HubInvitationCopy.copy(drinkName: "IPA", isIncognito: false, hasUsername: true)
        #expect(after.title == "IPA added")
        #expect(after.message == "Snap the moment? It posts to your friends.")
        let incognito = HubInvitationCopy.copy(drinkName: "IPA", isIncognito: true, hasUsername: true)
        #expect(incognito.message == "Snap the moment? It stays on your phone.")
    }

    // MARK: - Capture bar requests

    private let tapTime = Date(timeIntervalSince1970: 1_000_000)

    @Test func captureBarRequestIsOpenedOnce() {
        var state = HubInvitationState<String>()
        state.requestAction(.camera, eventId: "n1", now: tapTime)
        #expect(state.pendingAction?.action == .camera)
        let first = state.takePendingAction(runningNightId: "n1", now: tapTime.addingTimeInterval(0.4))
        let second = state.takePendingAction(runningNightId: "n1", now: tapTime.addingTimeInterval(0.5))
        #expect(first == .camera)
        #expect(second == nil)
        #expect(state.pendingAction == nil)
    }

    @Test func newerCaptureBarTapReplacesTheOneWaiting() {
        var state = HubInvitationState<String>()
        state.requestAction(.camera, eventId: "n1", now: tapTime)
        state.requestAction(.drink, eventId: "n1", now: tapTime.addingTimeInterval(0.2))
        let taken = state.takePendingAction(runningNightId: "n1", now: tapTime.addingTimeInterval(0.5))
        #expect(taken == .drink)
    }

    @Test func captureBarRequestGoesWithItsNight() {
        var state = HubInvitationState<String>()
        state.requestAction(.drink, eventId: "n1", now: tapTime)
        state.nightChanged(to: "n1")
        #expect(state.pendingAction?.action == .drink)
        state.nightChanged(to: nil)
        #expect(state.pendingAction == nil)

        // Taken once another night is running: nothing opens, and it is gone.
        state.requestAction(.camera, eventId: "n1", now: tapTime)
        let otherNight = state.takePendingAction(runningNightId: "n2", now: tapTime)
        #expect(otherNight == nil)
        #expect(state.pendingAction == nil)
    }

    @Test func captureBarRequestCancelledWhenSocialIsLeft() {
        var state = HubInvitationState<String>()
        state.requestAction(.camera, eventId: "n1", now: tapTime)
        state.cancelPendingAction()
        let taken = state.takePendingAction(runningNightId: "n1", now: tapTime)
        #expect(taken == nil)
    }

    @Test func staleCaptureBarRequestOpensNothing() {
        var state = HubInvitationState<String>()
        state.requestAction(.camera, eventId: "n1", now: tapTime)
        let late = tapTime.addingTimeInterval(HubCardRequest.lifetime + 1)
        let taken = state.takePendingAction(runningNightId: "n1", now: late)
        #expect(taken == nil)
        #expect(state.pendingAction == nil)
    }

    @Test func captureBarRequestLeavesTheInvitationAlone() throws {
        var state = invitationAfterADrink(card: UUID())
        let id = try #require(state.prompt?.id)
        state.requestAction(.camera, eventId: "n1", now: tapTime)
        _ = state.takePendingAction(runningNightId: "n1", now: tapTime)
        #expect(state.prompt?.id == id)
    }

    @Test func captureBarShowsOnlyWhileTheNightCardIsAwayOnARunningNight() {
        #expect(CaptureBar.shows(nightRunning: true, cardVisible: false, covered: false))
        // The card back on screen, no night, or something over the feed: no bar.
        #expect(!CaptureBar.shows(nightRunning: true, cardVisible: true, covered: false))
        #expect(!CaptureBar.shows(nightRunning: false, cardVisible: false, covered: false))
        #expect(!CaptureBar.shows(nightRunning: true, cardVisible: false, covered: true))
    }

    // MARK: - No photos from friends yet

    @Test func goToCameraUntilMyNightHasAPhoto() {
        // My night on and posting, nothing of mine yet; an earlier night's photos don't count.
        #expect(NoFriendPhotos.showsCameraButton(nightId: "n1", nightStartedAtMs: 1_000, isIncognito: false,
                                                 myPostNights: [500], pendingNights: ["n0"]))
        // Posted on this night, or one on its way: gone.
        #expect(!NoFriendPhotos.showsCameraButton(nightId: "n1", nightStartedAtMs: 1_000, isIncognito: false,
                                                  myPostNights: [1_000], pendingNights: []))
        #expect(!NoFriendPhotos.showsCameraButton(nightId: "n1", nightStartedAtMs: 1_000, isIncognito: false,
                                                  myPostNights: [], pendingNights: ["n1"]))
        // Incognito, or no night: never.
        #expect(!NoFriendPhotos.showsCameraButton(nightId: "n1", nightStartedAtMs: 1_000, isIncognito: true,
                                                  myPostNights: [], pendingNights: []))
        #expect(!NoFriendPhotos.showsCameraButton(nightId: nil, nightStartedAtMs: 0, isIncognito: false,
                                                  myPostNights: [], pendingNights: []))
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
}
