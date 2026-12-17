//
//  PostStampTests.swift
//  siptrackTests
//

import Foundation
import Testing
@testable import siptrack

/// The stamp under a post (the owner's final pick): the drink and which one it is, when, the
/// time out at the photo, and the BAC only when its owner shows it.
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

    @Test func withBACItSaysAllThree() {
        let night = SocialShots.night(startedMinutesAgo: 130, peak: 0.06)
        let row = PostStampRow(post(minutesAgo: 2, night: night, name: "Margarita", icon: "wine-outline",
                                    number: 3, bac: 0.0614), night: night)
        #expect(row.drinkValue == "Margarita")
        #expect(row.ordinal == "3rd")
        #expect(row.whenLine("Sat 14 Dec, 23:48") == "Drinking now · Sat 14 Dec, 23:48")
        #expect(row.outValue == "2 h 08")
        #expect(row.bacValue == "0.06 %")
        #expect(row.spokenText == "Margarita, 3rd drink, out 2 hours 8 minutes, BAC 0.06 percent")
    }

    @Test func withoutBACTheRowKeepsTwoColumns() {
        let night = SocialShots.night(startedMinutesAgo: 80, peak: 0.03)
        let row = PostStampRow(post(minutesAgo: 0, night: night, name: "Beer", icon: "beer-outline",
                                    number: 2, bac: nil), night: night)
        #expect(row.bacValue == nil)
        #expect(row.outValue == "1 h 20")
        #expect(row.spokenText == "Beer, 2nd drink, out 1 hour 20 minutes")
    }

    @Test func beforeTheFirstDrinkItSaysNoneYet() {
        let night = SocialShots.night(startedMinutesAgo: 5, peak: 0)
        let row = PostStampRow(post(minutesAgo: 0, night: night, name: nil, icon: nil, number: 0, bac: 0), night: night)
        #expect(row.drinkValue == "No drinks yet")
        #expect(row.whenLine("23:48") == "Night just started · 23:48")
        #expect(row.drinkSymbol == "moon.stars")
        #expect(row.outValue == "5 min")
        #expect(row.spokenText.hasPrefix("No drinks yet, out 5 minutes"))
    }

    @Test func theDrinkNumberIsOnlyWords() {
        let night = SocialShots.night(startedMinutesAgo: 270, peak: 0.09)
        let first = PostStampRow(post(minutesAgo: 250, night: night, name: "Beer", icon: "beer-outline",
                                      number: 1, bac: 0.01), night: night)
        let ninth = PostStampRow(post(minutesAgo: 0, night: night, name: "Mezcal", icon: "flask-outline",
                                      number: 9, bac: 0.09), night: night)
        #expect(first.ordinal == "1st")
        #expect(ninth.ordinal == "9th")
        #expect(ninth.outValue == "4 h 30")
        #expect(PostStampRow.ordinal(11) == "11th")
        #expect(PostStampRow.ordinal(12) == "12th")
        #expect(PostStampRow.ordinal(22) == "22nd")
        #expect(PostStampRow.ordinal(101) == "101st")
    }

    @Test func aDeletedDrinkTypeTakesItsNameFromTheNight() {
        // SocialShots' nights log Beer, Margarita, Beer 15, 30 and 45 minutes in.
        let night = SocialShots.night(startedMinutesAgo: 120, peak: 0.05)
        let row = PostStampRow(post(minutesAgo: 85, night: night, name: nil, icon: nil, number: 2, bac: nil), night: night)
        #expect(row.drinkValue == "Margarita")
        #expect(row.drinkIcon == "wine-outline")
    }

    @Test func aPostOnItsWayCountsFromItsNightStart() {
        let queued = SocialShots.queued(.uploading, attempts: 1, assetId: "a")
        let row = PostStampRow(queued)
        #expect(row.ordinal == "3rd")
        #expect(row.bacValue == "0.06 %")
        #expect(row.outValue != nil)
    }
}
