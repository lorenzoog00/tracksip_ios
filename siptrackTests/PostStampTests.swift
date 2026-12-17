//
//  PostStampTests.swift
//  siptrackTests
//

import Foundation
import Testing
@testable import siptrack

/// The stamp under a post, in the owner's wording: "Drink 4", "Out 2:04", "0.05 BAC", the BAC
/// only when its owner shows it, and the same in full words for VoiceOver.
@MainActor
struct PostStampTests {
    private let now = SocialShots.now

    private func post(minutesAgo: Double, night: SharedNight, name: String?, icon: String?,
                      number: Int, bac: Double?) -> PhotoPost {
        PhotoPost(id: "p", owner: "ana", startedAt: night.startedAtMs,
                  takenAt: now.addingTimeInterval(-minutesAgo * 60),
                  mainURL: URL(string: "https://shots.invalid/p.jpg")!, insetURL: nil,
                  drinkName: name, drinkIcon: icon, drinkNumber: number, bac: bac)
    }

    // MARK: - The words

    @Test func theDrinkNumberIsAPlainNumber() {
        #expect(PostStampFormat.drink(1) == "1")
        #expect(PostStampFormat.drink(4) == "4")
        #expect(PostStampFormat.drink(9) == "9")
    }

    @Test func timeOutIsHoursAndMinutes() {
        #expect(PostStampFormat.out(124 * 60) == "2:04")
        #expect(PostStampFormat.out(15 * 60) == "0:15")
        #expect(PostStampFormat.out(0) == "0:00")
        #expect(PostStampFormat.out(-60) == "0:00")
        #expect(PostStampFormat.spokenDuration(124 * 60) == "2 hours 4 minutes")
        #expect(PostStampFormat.spokenDuration(60 * 60) == "1 hour")
        #expect(PostStampFormat.spokenDuration(15 * 60) == "15 minutes")
    }

    @Test func bacHasTwoDecimals() {
        #expect(PostStampFormat.bac(0.0514) == "0.05")
        #expect(PostStampFormat.bac(0.061) == "0.06")
        #expect(PostStampFormat.bac(0) == "0.00")
    }

    @Test func theDrinkLineNamesTheDrink() {
        #expect(PostStampFormat.drinkName("Margarita", number: 4) == "Margarita")
        #expect(PostStampFormat.drinkName(nil, number: 2) == "Drink")
        #expect(PostStampFormat.drinkName(nil, number: 0) == "No drinks yet")
        #expect(PostStampFormat.when("23:48", number: 4) == "Drinking now · 23:48")
        #expect(PostStampFormat.when("23:48", number: 0) == "Night just started · 23:48")
    }

    // MARK: - From a post

    @Test func withBACVoiceOverReadsItAll() {
        let night = SocialShots.night(startedMinutesAgo: 126, peak: 0.06)
        let row = PostStampRow(post(minutesAgo: 2, night: night, name: "Margarita", icon: "wine-outline",
                                    number: 4, bac: 0.0514), night: night)
        #expect(row.spokenText == "Margarita, drink 4, out 2 hours 4 minutes, 0.05 BAC")
    }

    @Test func withoutBACThereIsNoBAC() {
        let night = SocialShots.night(startedMinutesAgo: 80, peak: 0.03)
        let row = PostStampRow(post(minutesAgo: 0, night: night, name: "Beer", icon: "beer-outline",
                                    number: 1, bac: nil), night: night)
        #expect(row.bac == nil)
        #expect(row.spokenText == "Beer, drink 1, out 1 hour 20 minutes")
    }

    @Test func beforeTheFirstDrinkThereIsNoDrinkNumber() {
        let night = SocialShots.night(startedMinutesAgo: 5, peak: 0)
        let row = PostStampRow(post(minutesAgo: 0, night: night, name: nil, icon: nil, number: 0, bac: nil), night: night)
        #expect(!row.hasDrink)
        #expect(row.spokenText == "No drinks yet, out 5 minutes")
    }

    @Test func aDeletedDrinkTypeTakesItsNameFromTheNight() {
        // SocialShots' nights log Beer, Margarita, Beer 15, 30 and 45 minutes in.
        let night = SocialShots.night(startedMinutesAgo: 120, peak: 0.05)
        let row = PostStampRow(post(minutesAgo: 85, night: night, name: nil, icon: nil, number: 2, bac: nil), night: night)
        #expect(row.drinkName == "Margarita")
        #expect(row.drinkIcon == "wine-outline")
    }

    @Test func aPostOnItsWayKeepsItsStamp() {
        let row = PostStampRow(SocialShots.queued(.uploading, attempts: 1, assetId: "a"))
        #expect(row.drinkNumber == 3)
        #expect(row.bac == 0.061)
        #expect(row.out != nil)
    }

    @Test func aShotOnThePreviewIsCutToWhatPosts() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let taken = start.addingTimeInterval(124 * 60)
        let stamp = PhotoStamp(drinkName: String(repeating: "M", count: 500), drinkIcon: "wine-outline",
                               drinkNumber: 4, bac: 9)
        let row = PostStampRow(stamp, takenAt: taken, nightStart: start)
        #expect(row.drinkName == stamp.clampedToServerLimits().drinkName)
        #expect(row.drinkNumber == 4)
        #expect(row.bac == nil)
        #expect(row.out.map(PostStampFormat.out) == "2:04")
        #expect(PostStampRow(stamp, takenAt: taken, nightStart: nil).out == nil)
    }
}
