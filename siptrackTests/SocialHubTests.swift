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

    @Test func newestNoticeHostRenders() {
        let root = UUID()
        let sheet = UUID()
        var hosts = NoticeHostStack()
        hosts.push(root)
        hosts.push(sheet)
        #expect(hosts.renders(sheet))
        #expect(!hosts.renders(root))
    }

    @Test func closingTheTopHostHandsBackToTheOneUnder() {
        let root = UUID()
        let sheet = UUID()
        var hosts = NoticeHostStack()
        hosts.push(root)
        hosts.push(sheet)
        hosts.pop(sheet)
        #expect(hosts.renders(root))
        #expect(!hosts.renders(sheet))
    }

    @Test func closingAHostUnderTheTopKeepsTheTop() {
        let root = UUID()
        let closing = UUID()
        let opening = UUID()
        var hosts = NoticeHostStack()
        hosts.push(root)
        hosts.push(closing)
        hosts.push(opening)
        hosts.pop(closing)
        #expect(hosts.renders(opening))
        hosts.pop(opening)
        #expect(hosts.renders(root))
    }

    @Test func aHostThatAppearsAgainMovesToTheTop() {
        let root = UUID()
        let sheet = UUID()
        var hosts = NoticeHostStack()
        hosts.push(root)
        hosts.push(sheet)
        hosts.push(root)
        #expect(hosts.renders(root))
        hosts.pop(root)
        #expect(hosts.renders(sheet))
    }

    @Test func noHostRendersWhenNoneIsOnScreen() {
        let root = UUID()
        var hosts = NoticeHostStack()
        #expect(!hosts.renders(root))
        hosts.push(root)
        hosts.pop(root)
        #expect(!hosts.renders(root))
    }

    // MARK: - Safety warnings before the water nudge

    @Test func waterNudgeWaitsWhileAWarningIsPending() {
        let warning = DrinkWarning(kind: .bacExceeded, title: "Do Not Drive", message: "Arrange a sober ride.", severity: .danger)
        #expect(!WarningQueue.shouldShowWaterNudge(activeWarnings: [warning]))
    }

    @Test func waterNudgeShowsOnceWarningsAreDismissed() {
        #expect(WarningQueue.shouldShowWaterNudge(activeWarnings: []))
    }
}
