//
//  AppTabBarTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
@testable import siptrack

/// The bottom tab bar's rules: what its centre does, what a tap on a tab does, when it hides,
/// where it sits, and what the live night pill says.
@MainActor
struct AppTabBarTests {
    // MARK: - Centre

    @Test func centreNeedsAnAccountToTrackANight() {
        #expect(AppTabBarCenterTap.action(signedIn: true, restoringSession: false, nightRunning: true) == .camera)
        #expect(AppTabBarCenterTap.action(signedIn: true, restoringSession: false, nightRunning: false) == .newNight)
        // Signed out: Create Account, never New Night.
        #expect(AppTabBarCenterTap.action(signedIn: false, restoringSession: false, nightRunning: false) == .createAccount)
        #expect(AppTabBarCenterTap.action(signedIn: false, restoringSession: false, nightRunning: true) == .createAccount)
        // A stored session still coming back at launch: neither, until it has.
        #expect(AppTabBarCenterTap.action(signedIn: false, restoringSession: true, nightRunning: false) == .waitForSession)
        #expect(AppTabBarCenterTap.createAccountHint == "Create an account first")
    }

    @Test func createAccountIsNeverPushedTwice() {
        var signUp = NavigationPath()
        signUp.append(Route.auth(signUp: true))
        var signIn = NavigationPath()
        signIn.append(Route.auth(signUp: false))
        var other = NavigationPath()
        other.append(Route.calendar)

        #expect(AppTabBarAccountRoute.path(from: NavigationPath()) == signUp)
        #expect(AppTabBarAccountRoute.path(from: other) == signUp)
        // Already up, either half: left alone.
        #expect(AppTabBarAccountRoute.path(from: signUp) == nil)
        #expect(AppTabBarAccountRoute.path(from: signIn) == nil)
    }

    // MARK: - Search

    @Test func searchAsksForAnAccountThenAUsername() {
        #expect(SearchTabStage.stage(signedIn: false, restoringSession: false, profileLoaded: false, hasUsername: false) == .createAccount)
        #expect(SearchTabStage.stage(signedIn: true, restoringSession: false, profileLoaded: true, hasUsername: false) == .chooseUsername)
        #expect(SearchTabStage.stage(signedIn: true, restoringSession: false, profileLoaded: true, hasUsername: true) == .search)
        // Before the profile has loaded, a missing one is not "no username" yet.
        #expect(SearchTabStage.stage(signedIn: true, restoringSession: false, profileLoaded: false, hasUsername: false) == .search)
        // A session still coming back at launch is not signed out.
        #expect(SearchTabStage.stage(signedIn: false, restoringSession: true, profileLoaded: false, hasUsername: false) == .search)
    }

    // MARK: - The centre's sheet and camera

    @Test func coversReportUpAndAskToClose() {
        let covers = AppTabBarCovers()
        #expect(covers.up == false)
        covers.report(up: true)
        #expect(covers.up)
        covers.report(up: false)
        #expect(covers.up == false)

        let before = covers.closeRequests
        covers.closeAll()
        covers.closeAll()
        #expect(covers.closeRequests == before &+ 2)
    }

    @Test func centreTakesAPhotoWhileANightRunsAndStartsOneOtherwise() {
        #expect(AppTabBarCenter.for(nightRunning: true) == .camera)
        #expect(AppTabBarCenter.for(nightRunning: false) == .startNight)
        #expect(AppTabBarCenter.camera.symbol == "camera")
        #expect(AppTabBarCenter.startNight.symbol == "moon.fill")
        #expect(AppTabBarCenter.camera.label == "Take a photo")
        #expect(AppTabBarCenter.startNight.label == "Start a night")
    }

    @Test func cameraHintSaysWhenPhotosStayOnThePhone() {
        // Incognito, then no username: nothing posts.
        #expect(AppTabBarCenter.cameraHint(isIncognito: true, hasUsername: true) == "Photos stay on your phone")
        #expect(AppTabBarCenter.cameraHint(isIncognito: false, hasUsername: false) == "Photos stay on your phone")
        // A night that posts: no hint.
        #expect(AppTabBarCenter.cameraHint(isIncognito: false, hasUsername: true).isEmpty)
    }

    @Test func theLensPicksTheSlotUnderTheFinger() {
        // 6 pt of padding, then five 70 pt slots.
        let width: CGFloat = 362
        #expect(AppTabBarLayout.slot(at: 10, barWidth: width) == 0)
        #expect(AppTabBarLayout.slot(at: 80, barWidth: width) == 1)
        #expect(AppTabBarLayout.slot(at: 181, barWidth: width) == 2)
        #expect(AppTabBarLayout.slot(at: 350, barWidth: width) == 4)
        #expect(AppTabBarLayout.slot(at: -40, barWidth: width) == 0)
        #expect(AppTabBarLayout.slot(at: 900, barWidth: width) == 4)
        #expect(AppTabBarLayout.slot(at: 50, barWidth: 0) == 0)
    }

    /// Five 70 pt slots after 6 pt: Social is 6 to 76, Nights 76 to 146, the centre to 216,
    /// Search to 286 and Settings to 356.
    @Test func aSlideToTheNextTabPicksIt() {
        func slot(_ start: CGFloat, _ end: CGFloat, open: Int) -> Int {
            AppTabBarLayout.slot(from: start, to: end, open: open, barWidth: 362)
        }
        // From the middle of one tab to the middle of the next, both ways.
        #expect(slot(41, 111, open: 0) == 1)
        #expect(slot(111, 41, open: 1) == 0)
        #expect(slot(251, 321, open: 3) == 4)
        #expect(slot(321, 251, open: 4) == 3)
        // Let go slowly, before it is all the way over.
        #expect(slot(41, 65, open: 0) == 1)
        #expect(slot(321, 297, open: 4) == 3)
        // Across the bar it is whatever is under the finger.
        #expect(slot(41, 251, open: 0) == 3)
        // A finger that only wobbles stays where it came down, wherever that was.
        #expect(slot(41, 55, open: 0) == 0)
        #expect(slot(74, 70, open: 0) == 0)
        // Nor does moving in from a tab's edge to its middle leave it.
        #expect(slot(140, 112, open: 1) == 1)
        // Past either end there is no next one.
        #expect(slot(41, 8, open: 0) == 0)
        #expect(slot(321, 352, open: 4) == 4)
        // The centre starts a night or opens the camera: only right on it.
        #expect(slot(111, 135, open: 1) == 1)
        #expect(slot(111, 181, open: 1) == 2)
        // A tap on another tab that slips is still that tab.
        #expect(slot(41, 65, open: 3) == 0)
    }

    @Test func aFlickGoesToTheNextTabHoweverShort() {
        func slot(_ start: CGFloat, _ end: CGFloat, open: Int, speed: CGFloat) -> Int {
            AppTabBarLayout.slot(from: start, to: end, speed: speed, open: open, barWidth: 362)
        }
        // From the middle of the open tab, or its far edge.
        #expect(slot(41, 57, open: 0, speed: 600) == 1)
        #expect(slot(10, 26, open: 0, speed: 600) == 1)
        #expect(slot(321, 305, open: 4, speed: -600) == 3)
        // One that has already reached the next tab goes no further.
        #expect(slot(41, 111, open: 0, speed: 600) == 1)
        // Past the centre to the tab on the other side, never onto it.
        #expect(slot(111, 130, open: 1, speed: 600) == 3)
        #expect(slot(111, 181, open: 1, speed: 600) == 3)
        #expect(slot(251, 232, open: 3, speed: -600) == 1)
        // Slow, barely moved or on its way back, it is no flick.
        #expect(slot(41, 57, open: 0, speed: 100) == 0)
        #expect(slot(41, 50, open: 0, speed: 600) == 0)
        #expect(slot(41, 57, open: 0, speed: -600) == 0)
        // At either end there is nowhere to go.
        #expect(slot(41, 20, open: 0, speed: -600) == 0)
        #expect(slot(321, 340, open: 4, speed: 600) == 4)
        // A quick tap on another tab that slips is still that tab, or the centre.
        #expect(slot(111, 130, open: 0, speed: 600) == 1)
        #expect(slot(181, 200, open: 0, speed: 600) == 2)
    }

    @Test func aMomentaryFlickCountsByItsAverage() {
        let start = Date(timeIntervalSince1970: 1_000)
        var finger = AppTabBarTouch(x: 41, at: start)
        finger.move(to: 71)
        // 30 pt in a tenth of a second, though the last sample caught it standing still.
        #expect(finger.speed(measured: 0, at: start.addingTimeInterval(0.1)) > AppTabBarLayout.flickSpeed)
        #expect(finger.speed(measured: 900, at: start.addingTimeInterval(0.1)) == 900)
        // A longer slide goes by how it ends: stopping first is no flick.
        #expect(finger.speed(measured: 0, at: start.addingTimeInterval(1)) == 0)
        #expect(finger.speed(measured: 0, at: start) == 0)
    }

    @Test func lettingGoPicksTheTabOrTheCentre() {
        #expect(AppTabBarPick.pick(slot: 0, selected: .home, isTap: true) == .tab(.social))
        #expect(AppTabBarPick.pick(slot: 3, selected: .home, isTap: false) == .tab(.search))
        #expect(AppTabBarPick.pick(slot: 2, selected: .home, isTap: true) == .center)
        #expect(AppTabBarPick.pick(slot: 2, selected: .home, isTap: false) == .center)
        // The open tab: a tap goes back to its root, a slide back to it does nothing.
        #expect(AppTabBarPick.pick(slot: 1, selected: .home, isTap: true) == .tab(.home))
        #expect(AppTabBarPick.pick(slot: 1, selected: .home, isTap: false) == .nothing)
        #expect(AppTabBarPick.pick(slot: 9, selected: .home, isTap: true) == .nothing)
        // Every tab has its own slot.
        for tab in [AppTab.social, .home, .search, .settings] {
            #expect(AppTabBarPick.pick(slot: AppTabBarLayout.slot(of: tab), selected: tab, isTap: true) == .tab(tab))
        }
        #expect(AppTabBarLayout.tabs[AppTabBarLayout.centerSlot] == nil)
    }

    @Test func aTapIsShortAndStaysPut() {
        let start = Date(timeIntervalSince1970: 1_000)
        var finger = AppTabBarTouch(x: 100, at: start)
        #expect(finger.isTap(at: start.addingTimeInterval(0.1)))
        // Resting on the bar for a look is no tap.
        #expect(!finger.isTap(at: start.addingTimeInterval(1)))
        finger.move(to: 106)
        #expect(finger.isTap(at: start.addingTimeInterval(0.1)))
        finger.move(to: 150)
        #expect(!finger.isTap(at: start.addingTimeInterval(0.1)))
        // Sliding back to where it started is still a slide.
        finger.move(to: 100)
        #expect(!finger.isTap(at: start.addingTimeInterval(0.1)))
    }

    /// Settings is 286 to 356 along a 362 pt bar.
    @Test func lettingGoFarAboveTheBarPicksNothing() {
        let width: CGFloat = 362
        let start = Date(timeIntervalSince1970: 1_000)
        var finger = AppTabBarTouch(x: 321, at: start)
        for y: CGFloat in [30, 100, -60] {
            finger.move(to: CGPoint(x: 322, y: y), at: start)
            #expect(finger.reaches)
            #expect(finger.slot(open: 4, barWidth: width) == 4)
        }
        finger.move(to: CGPoint(x: 322, y: -200), at: start)
        #expect(!finger.reaches)
        #expect(finger.slot(open: 4, barWidth: width) == nil)
        #expect(finger.slot(open: 0, speed: 900, barWidth: width) == nil)
        #expect(AppTabBarPick.pick(slot: nil, selected: .settings, isTap: true) == .nothing)
        // Nothing stays lifted or pressed up there.
        #expect(!finger.liftsLens(barWidth: width, reduceMotion: false))
        var onCenter = AppTabBarTouch(x: 181, at: start)
        onCenter.move(to: CGPoint(x: 181, y: -200), at: start)
        #expect(!onCenter.pressesCenter(barWidth: width))
        onCenter.move(to: CGPoint(x: 181, y: 30), at: start)
        #expect(onCenter.pressesCenter(barWidth: width))
    }

    /// Out of reach and back is the same touch: it used to start a new one, whose age and
    /// distance counted from where it came back.
    @Test func aFingerThatComesBackIntoReachIsStillTheSameTouch() {
        let width: CGFloat = 362
        let start = Date(timeIntervalSince1970: 1_000)
        // A second above the bar and back onto Settings, already open: a rest, no tap, so
        // the screen pushed on Settings stays.
        var rest = AppTabBarTouch(x: 321, at: start)
        rest.move(to: CGPoint(x: 322, y: -200), at: start.addingTimeInterval(0.5))
        rest.move(to: CGPoint(x: 325, y: 30), at: start.addingTimeInterval(1))
        let restEnds = start.addingTimeInterval(1.2)
        #expect(rest.reaches && !rest.slid)
        #expect(!rest.isTap(at: restEnds))
        #expect(AppTabBarPick.pick(slot: rest.slot(open: 4, barWidth: width), selected: .settings,
                                   isTap: rest.isTap(at: restEnds)) == .nothing)
        // A slide off Social, up and back, let go a moment after: how fast it goes is
        // measured, not averaged over the moment since it came back, so it is no flick.
        var slide = AppTabBarTouch(x: 41, at: start)
        slide.move(to: CGPoint(x: 58, y: 30), at: start.addingTimeInterval(0.3))
        let ticksOnSocial = slide.ticks(from: 1, to: 0)
        #expect(ticksOnSocial)
        slide.move(to: CGPoint(x: 58, y: -200), at: start.addingTimeInterval(0.6))
        slide.move(to: CGPoint(x: 58, y: 30), at: start.addingTimeInterval(1))
        let slideEnds = start.addingTimeInterval(1.07)
        #expect(slide.slid)
        #expect(slide.speed(measured: 0, at: slideEnds) == 0)
        #expect(slide.slot(open: 0, speed: slide.speed(measured: 0, at: slideEnds), barWidth: width) == 0)
        // What the lens ticked onto before it left still counts.
        #expect(slide.ticked == 0)
        // Let go fast, it is a flick to Nights; a tap that slips is not, however fast.
        #expect(slide.slot(open: 0, speed: 600, barWidth: width) == 1)
        var slip = AppTabBarTouch(x: 41, at: start)
        slip.move(to: 50)
        #expect(slip.slot(open: 0, speed: 600, barWidth: width) == 0)
    }

    /// The lens keeps close behind a slide only once it has had the time to come to the
    /// finger: lifted on another tab than the open one, it used to change pace on its way.
    @Test func theLensKeepsCloseBehindASlideOnceItHasCome() {
        let start = Date(timeIntervalSince1970: 1_000)
        var finger = AppTabBarTouch(x: 321, at: start)
        finger.liftedAt = start
        // A tap never has it following: it stays on its tab.
        finger.move(to: CGPoint(x: 325, y: 30), at: start.addingTimeInterval(1))
        #expect(!finger.followed)
        var slide = AppTabBarTouch(x: 321, at: start)
        slide.move(to: CGPoint(x: 300, y: 30), at: start.addingTimeInterval(0.05))
        #expect(slide.slid && !slide.followed)
        slide.liftedAt = start
        slide.move(to: CGPoint(x: 290, y: 30), at: start.addingTimeInterval(0.1))
        #expect(!slide.followed)
        slide.move(to: CGPoint(x: 250, y: 30), at: start.addingTimeInterval(AppTabBarLayout.liftTime + 0.02))
        #expect(slide.followed)
        // Out of reach the lens goes home, and has its way to come again.
        slide.move(to: CGPoint(x: 250, y: -200), at: start.addingTimeInterval(0.5))
        #expect(!slide.followed)
        slide.move(to: CGPoint(x: 250, y: 30), at: start.addingTimeInterval(0.8))
        #expect(!slide.followed && slide.liftedAt == nil)
        slide.liftedAt = start.addingTimeInterval(0.8)
        slide.move(to: CGPoint(x: 240, y: 30), at: start.addingTimeInterval(0.85))
        #expect(!slide.followed)
        slide.move(to: CGPoint(x: 200, y: 30), at: start.addingTimeInterval(1))
        #expect(slide.followed)
    }

    @Test func thePillSitsInsideTheBarBehindItsTab() {
        let width: CGFloat = 362
        let pill = AppTabBarLayout.pillSize(barWidth: width)
        #expect(pill.height < AppTabBarLayout.height)
        let first = AppTabBarLayout.slotCenter(0, barWidth: width) - pill.width / 2
        let last = AppTabBarLayout.slotCenter(AppTabBarLayout.slots - 1, barWidth: width) + pill.width / 2
        #expect(abs(first - AppTabBarLayout.rowPadding) < 0.001)
        #expect(abs(last - (width - AppTabBarLayout.rowPadding)) < 0.001)
    }

    @Test func theLensIsThePillGrownAndStaysInsideTheBar() {
        let width: CGFloat = 362
        let pill = AppTabBarLayout.pillSize(barWidth: width)
        let lens = AppTabBarLayout.lensSize(barWidth: width)
        #expect(lens.width > pill.width)
        #expect(lens.height > pill.height)
        #expect(lens.height < AppTabBarLayout.height)
        // The pill is scaled into it, and is itself until it lifts.
        let scale = AppTabBarLayout.markScale(lifted: true, barWidth: width)
        #expect(abs(pill.width * scale.width - lens.width) < 0.001)
        #expect(abs(pill.height * scale.height - lens.height) < 0.001)
        #expect(AppTabBarLayout.markScale(lifted: false, barWidth: width) == CGSize(width: 1, height: 1))
        // Before the bar has a width there is no pill to scale.
        #expect(AppTabBarLayout.markScale(lifted: true, barWidth: 0) == CGSize(width: 1, height: 1))
    }

    /// Five 70 pt slots after 6 pt: Nights is 76 to 146, the centre 146 to 216.
    @Test func theMarkLiftsAsAFingerLandsOnATab() {
        let width: CGFloat = 362
        var onNights = AppTabBarTouch(x: 111, at: .distantPast)
        #expect(onNights.liftsLens(barWidth: width, reduceMotion: false))
        // Reduce Motion: a tap moves the pill and lifts nothing. A slide still brings the lens.
        #expect(!onNights.liftsLens(barWidth: width, reduceMotion: true))
        onNights.move(to: 130)
        #expect(onNights.liftsLens(barWidth: width, reduceMotion: true))
    }

    @Test func aPressOnTheCentreLiftsNothingUntilItLeavesTheCentre() {
        let width: CGFloat = 362
        var press = AppTabBarTouch(x: 170, at: .distantPast)
        #expect(press.pressesCenter(barWidth: width))
        #expect(!press.liftsLens(barWidth: width, reduceMotion: false))
        // A thumb that rolls further than a slide takes, still on the centre: it used to
        // send the lens across the bar from the open tab.
        press.move(to: 190)
        #expect(press.slid)
        #expect(press.pressesCenter(barWidth: width))
        #expect(!press.liftsLens(barWidth: width, reduceMotion: false))
        // Off the centre, the lens comes up under it.
        press.move(to: 230)
        #expect(!press.pressesCenter(barWidth: width))
        #expect(press.liftsLens(barWidth: width, reduceMotion: false))
        // A slip over the centre's edge that is no slide is still the press it began as.
        var slip = AppTabBarTouch(x: 212, at: .distantPast)
        slip.move(to: 220)
        #expect(!slip.slid)
        #expect(slip.pressesCenter(barWidth: width))
        #expect(!slip.liftsLens(barWidth: width, reduceMotion: false))
        #expect(slip.slot(open: 0, barWidth: width) == AppTabBarLayout.centerSlot)
        // A slide that began on a tab takes its lens over the centre and presses nothing,
        // under Reduce Motion too, where the lens comes up only once it slides.
        var slide = AppTabBarTouch(x: 111, at: .distantPast)
        slide.move(to: 181)
        #expect(!slide.pressesCenter(barWidth: width))
        #expect(slide.liftsLens(barWidth: width, reduceMotion: false))
        #expect(slide.liftsLens(barWidth: width, reduceMotion: true))
    }

    /// The middle of the lens for a finger that came down at `start` and is now at `x`.
    private func lensX(from start: CGFloat, to x: CGFloat, barWidth: CGFloat) -> CGFloat {
        var finger = AppTabBarTouch(x: start, at: .distantPast)
        finger.move(to: x)
        return finger.lensX(barWidth: barWidth)
    }

    @Test func theLensSitsUnderASlidingFingerAndStopsInsideTheEnds() {
        let width: CGFloat = 362
        let lens = AppTabBarLayout.lensSize(barWidth: width)
        // Centred on a finger over Search.
        #expect(lensX(from: 41, to: 251, barWidth: width) == 251)
        // As far from either end of the bar as from its top.
        let edge = (AppTabBarLayout.height - lens.height) / 2
        let first = lensX(from: 41, to: 0, barWidth: width)
        let last = lensX(from: 41, to: 900, barWidth: width)
        #expect(abs(first - lens.width / 2 - edge) < 0.001)
        #expect(abs(last + lens.width / 2 - (width - edge)) < 0.001)
        // On the end tabs it has nowhere to move to: it lifts where the pill is.
        #expect(abs(first - AppTabBarLayout.slotCenter(0, barWidth: width)) < 0.001)
        #expect(abs(last - AppTabBarLayout.slotCenter(AppTabBarLayout.slots - 1, barWidth: width)) < 0.001)
    }

    /// Five 70 pt slots after 6 pt: Nights is 76 to 146, its middle 111.
    @Test func aTapLiftsTheMarkOnItsTabAndASlideBringsItUnderTheFinger() {
        let width: CGFloat = 362
        #expect(abs(lensX(from: 84, to: 84, barWidth: width) - 111) < 0.001)
        #expect(abs(lensX(from: 140, to: 140, barWidth: width) - 111) < 0.001)
        #expect(lensX(from: 111, to: 140, barWidth: width) == 140)
    }

    /// Social ends and Nights begins at 76.
    @Test func aTouchStaysOnTheTabItCameDownOnUntilItSlides() {
        let width: CGFloat = 362
        for open in [0, 3] {
            var slip = AppTabBarTouch(x: 70, at: .distantPast)
            slip.move(to: 79)
            // Over the edge onto Nights, but no slide: still Social, and the lens stays on it
            // instead of going to Nights and back.
            #expect(!slip.slid)
            #expect(slip.slot(open: open, barWidth: width) == 0)
            #expect(abs(slip.lensX(barWidth: width) - AppTabBarLayout.slotCenter(0, barWidth: width)) < 0.001)
            // Sliding, it is on the tab under it, and the lens comes under the finger.
            slip.move(to: 83)
            #expect(slip.slid)
            #expect(slip.slot(open: open, barWidth: width) == 1)
            #expect(slip.lensX(barWidth: width) == 83)
        }
    }

    @Test func theSettleWaitsOutWhatIsLeftOfTheLift() {
        let lift = AppTabBarLayout.liftTime
        let start = Date(timeIntervalSince1970: 1_000)
        var finger = AppTabBarTouch(x: 181, at: start)
        // Let go at once, the mark still gets its time up.
        #expect(finger.settleDelay(at: start) == lift)
        #expect(abs(finger.settleDelay(at: start.addingTimeInterval(0.07)) - (lift - 0.07)) < 0.001)
        // Held for longer than that, as any slide is, it settles on letting go.
        #expect(finger.settleDelay(at: start.addingTimeInterval(2)) == 0)
        // A clock that went backwards never makes it wait longer.
        #expect(finger.settleDelay(at: start.addingTimeInterval(-5)) == lift)
        // A press on the centre lifts nothing until it slides off: the time counts from then.
        finger.liftedAt = start.addingTimeInterval(2)
        #expect(abs(finger.settleDelay(at: start.addingTimeInterval(2.03)) - (lift - 0.03)) < 0.001)
        // As it goes out of reach too: the lens it lets down is the one that just lifted.
        finger.move(to: CGPoint(x: 230, y: -200), at: start.addingTimeInterval(2.03))
        #expect(abs(finger.settleDelay(at: start.addingTimeInterval(2.03)) - (lift - 0.03)) < 0.001)
    }

    /// One tick for one pick: the bar ticks as the lens comes onto a tab, and letting go
    /// there (`ticked`) owes no second one.
    @Test func theLensTicksOnlyUnderTheFinger() {
        var finger = AppTabBarTouch(x: 41, at: Date(timeIntervalSince1970: 1_000))
        // Lifting on the tab it came down on, and going down again, are silent.
        let lifting = finger.ticks(from: nil, to: 0), settling = finger.ticks(from: 0, to: nil)
        #expect(!lifting && !settling && finger.ticked == nil)
        finger.move(to: 110)
        let ontoNights = finger.ticks(from: 0, to: 1)
        #expect(ontoNights && finger.ticked == 1)
        // Out of reach the lens goes home to the open tab in silence, and that is no pick.
        finger.move(to: CGPoint(x: 110, y: -200), at: finger.startedAt)
        let goingHome = finger.ticks(from: 1, to: 0)
        #expect(!goingHome && finger.ticked == 1)
    }

    @Test func theTabUnderTheLensReadsAsChosen() {
        // No lens: the open tab.
        #expect(AppTabBarLayout.litTab(lensSlot: nil, selected: .social) == .social)
        // The lens over Search, with Social still open.
        #expect(AppTabBarLayout.litTab(lensSlot: 3, selected: .social) == .search)
        // Over the centre, which is no tab: none.
        #expect(AppTabBarLayout.litTab(lensSlot: AppTabBarLayout.centerSlot, selected: .social) == nil)
        #expect(AppTabBarLayout.litTab(lensSlot: 9, selected: .home) == .home)
    }

    @Test func aPageAsksForTheRoomItIsMissingOverTheBar() {
        #expect(AppTabBarLayout.missingRoom(pageBottom: 818, barTop: 722) == 96)
        // Already above the bar, the bar hidden, or not measured yet.
        #expect(AppTabBarLayout.missingRoom(pageBottom: 722, barTop: 722) == 0)
        #expect(AppTabBarLayout.missingRoom(pageBottom: 400, barTop: 722) == 0)
        #expect(AppTabBarLayout.missingRoom(pageBottom: 818, barTop: nil) == 0)
        #expect(AppTabBarLayout.missingRoom(pageBottom: nil, barTop: 722) == 0)
    }

    @Test func startNightGoldIsTheAccent() {
        #expect(AppTabBar.startNightColor == DSColor.accent)
    }

    // MARK: - Tabs

    @Test func tabsAreNamedAndLabelledForVoiceOver() {
        #expect(AppTabBarText.title(.social) == "Social")
        #expect(AppTabBarText.title(.home) == "Nights")
        #expect(AppTabBarText.title(.search) == "Search")
        #expect(AppTabBarText.title(.settings) == "Settings")
        #expect(AppTabBarText.label(.social, unseenActivity: 0, friendsOut: false, nightRunning: false) == "Social")
        #expect(AppTabBarText.label(.social, unseenActivity: 1, friendsOut: true, nightRunning: false)
                == "Social, 1 new")
        #expect(AppTabBarText.label(.social, unseenActivity: 3, friendsOut: false, nightRunning: false)
                == "Social, 3 new")
        #expect(AppTabBarText.label(.social, unseenActivity: 0, friendsOut: true, nightRunning: false)
                == "Social, friends out now")
        #expect(AppTabBarText.label(.home, unseenActivity: 0, friendsOut: false, nightRunning: true)
                == "Nights, night running")
        #expect(AppTabBarText.label(.home, unseenActivity: 2, friendsOut: true, nightRunning: false) == "Nights")
        #expect(AppTabBarText.label(.settings, unseenActivity: 2, friendsOut: true, nightRunning: true) == "Settings")
    }

    @Test func bellLabelSaysHowManyAreNew() {
        #expect(ActivityText.bellLabel(0) == "Activity")
        #expect(ActivityText.bellLabel(3) == "Activity, 3 new")
    }

    @Test func anotherTabSelectsAndTheSameOneReselects() {
        #expect(AppTabTap.action(tapped: .home, selected: .social) == .select)
        #expect(AppTabTap.action(tapped: .search, selected: .settings) == .select)
        #expect(AppTabTap.action(tapped: .social, selected: .social) == .reselect)
        #expect(AppTabTap.action(tapped: .home, selected: .home) == .reselect)
        #expect(AppTabTap.action(tapped: .settings, selected: .settings) == .reselect)
    }

    @Test func reselectPopsToTheRootThenGoesToTheTop() {
        #expect(AppTabReselect.action(for: .home, atRoot: false) == .popToRoot)
        #expect(AppTabReselect.action(for: .home, atRoot: true) == .scrollToTop)
        #expect(AppTabReselect.action(for: .search, atRoot: false) == .popToRoot)
        #expect(AppTabReselect.action(for: .settings, atRoot: false) == .popToRoot)
        #expect(AppTabReselect.action(for: .settings, atRoot: true) == .scrollToTop)
        // Social's feed pops and scrolls itself.
        #expect(AppTabReselect.action(for: .social, atRoot: false) == .feedToTop)
        #expect(AppTabReselect.action(for: .social, atRoot: true) == .feedToTop)
    }

    // MARK: - Hiding

    @Test func aScreenHidesTheBarUntilEveryClaimHasGone() {
        var claims = AppTabBarClaims()
        #expect(!claims.hidesBar)
        claims.hide("night")
        #expect(claims.hidesBar)
        #expect(claims.holds("night"))
        claims.hide("guided night")
        claims.release("night")
        #expect(claims.hidesBar)
        claims.release("guided night")
        #expect(!claims.hidesBar)
        // Releasing a claim never made changes nothing.
        claims.release("never")
        #expect(!claims.hidesBar)
        #expect(!claims.holds("never"))
    }

    @Test func aNightCameraKeepsTheBarHiddenUntilAMomentAfterItCloses() {
        let left = Date(timeIntervalSince1970: 1_000_000)
        var release = ScreenClaimRelease(leftAt: left, grace: ScreenClaimRelease.tabBarGrace)
        let justLeft = release.isOver(cameraShowing: false, now: left.addingTimeInterval(0.1))
        #expect(!justLeft)
        // The camera came up over the night screen: held for as long as it shows.
        let underCamera = release.isOver(cameraShowing: true, now: left.addingTimeInterval(30))
        #expect(!underCamera)
        let cameraJustClosed = release.isOver(cameraShowing: false, now: left.addingTimeInterval(30.1))
        #expect(!cameraJustClosed)
        let afterGrace = release.isOver(cameraShowing: false, now: left.addingTimeInterval(30 + ScreenClaimRelease.tabBarGrace + 0.01))
        #expect(afterGrace)
    }

    @Test func backBringsTheBarStraightAway() {
        let left = Date(timeIntervalSince1970: 1_000_000)
        var release = ScreenClaimRelease(leftAt: left, grace: ScreenClaimRelease.tabBarGrace)
        let afterGrace = release.isOver(cameraShowing: false, now: left.addingTimeInterval(ScreenClaimRelease.tabBarGrace + 0.01))
        #expect(afterGrace)
        #expect(ScreenClaimRelease.tabBarGrace <= 0.5)
    }

    @Test func barStepsAsideForAScreenOrTheKeyboard() {
        #expect(AppTabBarLayout.shows(hiddenByScreen: false, keyboardUp: false))
        #expect(!AppTabBarLayout.shows(hiddenByScreen: true, keyboardUp: false))
        #expect(!AppTabBarLayout.shows(hiddenByScreen: false, keyboardUp: true))
        #expect(!AppTabBarLayout.shows(hiddenByScreen: true, keyboardUp: true))
    }

    // MARK: - Layout

    @Test func barSitsJustClearOfAHomeIndicator() {
        #expect(AppTabBarLayout.bottomMargin(overHomeIndicator: true) == 4)
        // A Home button: the safe area ends at the edge of the screen.
        #expect(AppTabBarLayout.bottomMargin(overHomeIndicator: false) == 12)
    }

    @Test func toastsSitAboveTheBarAndItsCentre() {
        let room = AppTabBarLayout.toastRoom(margin: 4)
        #expect(room == AppTabBarLayout.height + 4)
    }

    @Test func cameraAndItsRingStayInsideTheBar() {
        #expect(AppTabBarLayout.centerSize < AppTabBarLayout.cameraRingSize)
        // Even the soft ring at its widest, as it fades.
        #expect(AppTabBarLayout.cameraRingSize * AppTabBarLayout.cameraRingPulse <= AppTabBarLayout.height)
    }

    @Test func labelsHideAtAccessibilitySizes() {
        #expect(AppTabBarLayout.showsLabels(at: .large))
        #expect(AppTabBarLayout.showsLabels(at: .xxxLarge))
        #expect(!AppTabBarLayout.showsLabels(at: .accessibility1))
        #expect(!AppTabBarLayout.showsLabels(at: .accessibility5))
    }

    // MARK: - Live night pill

    @Test func pillSaysTheNightForVoiceOver() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let now = start.addingTimeInterval(89 * 60 + 20)
        #expect(LiveNightPillText.label(bac: 0.035, since: start, now: now, drivingMode: false, incognito: false)
                == "Your night, BAC 0.03 percent, 1 hour 29 minutes")
        #expect(LiveNightPillText.label(bac: 0.08, since: start, now: now, drivingMode: true, incognito: false)
                == "Your night, BAC 0.08 percent, 1 hour 29 minutes, driving mode")
        #expect(LiveNightPillText.label(bac: 0, since: start, now: start.addingTimeInterval(35 * 60),
                                        drivingMode: false, incognito: true)
                == "Your night, BAC 0.00 percent, 35 minutes, incognito")
    }

    @Test func pillShowsTheBACAndHowLongTheNightHasRun() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        #expect(BACFormat.text(0.0351, .glance) == "0.03")
        #expect(BACFormat.text(-0.01, .glance) == "0.00")
        #expect(LiveNightPillText.elapsed(since: start, now: start.addingTimeInterval(89 * 60 + 30)) == "1h 29m")
        #expect(LiveNightPillText.elapsed(since: start, now: start.addingTimeInterval(35 * 60)) == "35m")
        // A start still ahead: the phone's clock moved back.
        #expect(LiveNightPillText.elapsed(since: start, now: start.addingTimeInterval(-600)) == "0m")
    }

    @Test func pillSaysHowLongInWords() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        #expect(LiveNightPillText.spokenElapsed(since: start, now: start.addingTimeInterval(95 * 60)) == "1 hour 35 minutes")
        #expect(LiveNightPillText.spokenElapsed(since: start, now: start.addingTimeInterval(61 * 60)) == "1 hour 1 minute")
        #expect(LiveNightPillText.spokenElapsed(since: start, now: start.addingTimeInterval(120 * 60)) == "2 hours")
        #expect(LiveNightPillText.spokenElapsed(since: start, now: start.addingTimeInterval(60)) == "1 minute")
    }
}

struct RingPeriodTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let today = Date(timeIntervalSince1970: 1_700_000_000)

    private func length(_ period: RingPeriod, from: Date, to: Date) -> Int {
        let days = period.days(today: today, customFrom: from, customTo: to, calendar: calendar)
        return (calendar.dateComponents([.day], from: days.from, to: days.to).day ?? 0) + 1
    }

    @Test func fixedPeriodsEndTodayAndCustomTakesEitherOrder() {
        #expect(length(.week, from: today, to: today) == 7)
        #expect(length(.twoWeeks, from: today, to: today) == 14)
        #expect(length(.month, from: today, to: today) == 30)
        let earlier = today.addingTimeInterval(-3 * 86_400)
        #expect(length(.custom, from: today, to: earlier) == 4)
    }

    @Test func swipingStopsAtTheEnds() {
        #expect(RingPeriod.week.stepped(by: -1) == .week)
        #expect(RingPeriod.week.stepped(by: 1) == .twoWeeks)
        #expect(RingPeriod.custom.stepped(by: 1) == .custom)
    }

    @MainActor
    @Test func theRingGivesFromZeroAndOnlySideways() {
        // Where the drag starts, nothing yet: no jump under the finger.
        #expect(NightsPeriodHero.pull(for: CGSize(width: 20, height: 0)) == 0)
        #expect(NightsPeriodHero.pull(for: CGSize(width: 60, height: 5)) == 10)
        #expect(NightsPeriodHero.pull(for: CGSize(width: -60, height: 5)) == -10)
        // A drag that turns into a scroll lets the ring back.
        #expect(NightsPeriodHero.pull(for: CGSize(width: 60, height: 60)) == 0)
        #expect(NightsPeriodHero.pull(for: CGSize(width: 60, height: 200)) == 0)
    }
}

struct RingMetricTests {
    private let nights = [
        NightNumbers(drinks: 4, calories: 600, peakBAC: 0.08),
        NightNumbers(drinks: 0, calories: 0, peakBAC: 0),
        NightNumbers(drinks: 6, calories: 250, peakBAC: 0.12),
    ]

    @Test func totalsAddUpOverTheNights() {
        #expect(RingMetric.drinks.value(of: nights) == 10)
        #expect(RingMetric.calories.value(of: nights) == 850)
        #expect(RingMetric.nights.value(of: nights) == 3)
    }

    @Test func averagePeakLeavesOutNightsWithoutADrink() {
        #expect(abs(RingMetric.peakBAC.value(of: nights) - 0.1) < 0.000_001)
        #expect(RingMetric.peakBAC.value(of: []) == 0)
    }

    @Test func turningCaloriesOffTakesThemOffTheRing() {
        #expect(RingMetric.choices(showsCalories: true).contains(.calories))
        #expect(!RingMetric.choices(showsCalories: false).contains(.calories))
        #expect(RingMetric.chosen("calories", showsCalories: true) == .calories)
        #expect(RingMetric.chosen("calories", showsCalories: false) == .drinks)
        #expect(RingMetric.chosen("nights", showsCalories: false) == .nights)
        #expect(RingMetric.chosen("", showsCalories: true) == .drinks)
    }

    @Test func numbersReadTheWayTheyShow() {
        #expect(RingMetric.peakBAC.formatted(0.1) == "0.100")
        #expect(RingMetric.drinks.formatted(10) == "10")
        #expect(RingMetric.drinks.unit(1) == "drink")
        #expect(RingMetric.nights.unit(3) == "nights out")
        #expect(RingMetric.nights.detail(nights: 3, days: 7) == "in 7 days")
        #expect(RingMetric.drinks.detail(nights: 1, days: 7) == "1 night")
    }
}

private extension AppTabBarTouch {
    /// Along the bar, on it.
    mutating func move(to x: CGFloat) {
        move(to: CGPoint(x: x, y: 30), at: startedAt)
    }
}
