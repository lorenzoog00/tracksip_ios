//
//  NightProgressScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
@testable import siptrack

/// "How am I going?", the night in progress: what its numbers are, and how it looks at the
/// default text size and at AX3. The numbers are pinned to the calculations they come from
/// (`BACCalculator`, `BACPath`, `NightStats`), so they hold while the screen's own sums move.
/// The PNGs land in `build/screenshots/night/`.
@Suite(.serialized)
@MainActor
struct NightProgressScreenshotTests {
    // MARK: - Pictures

    @Test func rendersEveryKindOfNight() async throws {
        try await ScreenshotRig.shoot([
            ("progress-driving", AnyView(NightProgressContent(snapshot: Self.driving.snapshot, actions: .inert))),
            ("progress-rising", AnyView(NightProgressContent(snapshot: Self.rising.snapshot, actions: .inert))),
            ("progress-with-food", AnyView(NightProgressContent(snapshot: Self.withFood.snapshot, actions: .inert))),
            ("progress-nothing-yet", AnyView(NightProgressContent(snapshot: Self.nothingYet.snapshot, actions: .inert))),
        ], into: "night/before")
    }

    // MARK: - Numbers

    @Test func countsTheTimeToSoberFromTheLevelNow() throws {
        let night = Self.driving
        let sober = try #require(night.snapshot.cells.first { $0.id == "sober" })
        let hours = BACCalculator.hoursToZeroBAC(night.bac, profile: Self.profile)
        #expect(night.bac >= 0.005)
        #expect(sober.value == NightFormat.duration(hours * 3600))
        #expect(sober.label == "Sober around \(NightReview.time(night.now.addingTimeInterval(hours * 3600)))")
    }

    @Test func countsTheTimeOverTheLimitOnTheNightsCurve() throws {
        let night = Self.driving
        let above = try #require(night.snapshot.cells.first { $0.id == "above" })
        let seconds = night.review.path.above(Self.profile.resolvedBACLimit).seconds
        #expect(seconds >= 60)
        #expect(above.value == NightFormat.duration(seconds))
        #expect(above.tone == .alcohol)
    }

    @Test func saysNoneUnderTheLimit() throws {
        let night = Self.rising
        let event = NightEvent(id: night.review.event.id, userId: nil, name: "Rooftop", startTime: Self.time(0),
                               endTime: nil, drivingMode: true, bacLimit: 0.5, targetBAC: nil, notes: nil,
                               aiReport: nil, createdAt: Self.time(0), stomachState: nil, stomachStateTimestamp: nil)
        let snapshot = Self.make(event, drinks: night.review.entries, now: night.now).snapshot
        let above = try #require(snapshot.cells.first { $0.id == "above" })
        #expect(above.value == "None")
        #expect(above.tone == .neutral)
    }

    @Test func writesEachDrinksCaloriesFromTheNightsOneSum() {
        let night = Self.driving
        for entry in night.review.entries {
            let row = night.snapshot.timeline.first { $0.id == "drink-\(entry.id)" }
            let calories = Int(NightStats.totalCalories([entry], drinkTypes: DrinkType.presets))
            #expect(calories > 0)
            #expect(row?.subtitle.hasSuffix("\(calories) cal") == true)
        }
        let total = night.snapshot.cells.first { $0.id == "calories" }
        #expect(total?.value == "\(Int(NightStats.totalCalories(night.review.entries, drinkTypes: DrinkType.presets)))")
    }

    @Test func holdsThePeakForTwentyMinutesWhenItIsClose() {
        let now = Self.time(3)
        let recent = BACDataPoint(date: now.addingTimeInterval(-10 * 60), bac: 0.08)
        let earlier = BACDataPoint(date: now.addingTimeInterval(-30 * 60), bac: 0.08)
        #expect(NightProgressSnapshot.phase(current: 0.072, projection: [], peak: recent, now: now) == .atPeak)
        let falling = NightProgressSnapshot.phase(current: 0.072, projection: [], peak: earlier, now: now)
        if case .falling(let below) = falling {
            #expect(abs(below - 0.008) < 0.000_001)
        } else {
            Issue.record("Expected falling, got \(falling)")
        }
        // A curve still climbing wins over a peak just behind.
        let ahead = [BACDataPoint(date: now.addingTimeInterval(1800), bac: 0.09)]
        #expect(NightProgressSnapshot.phase(current: 0.072, projection: ahead, peak: recent, now: now) == .rising)
    }

    @Test func showsTheDrivingCellsOnlyInDrivingMode() {
        #expect(Self.driving.snapshot.cells.contains { $0.id == "sober" })
        #expect(!Self.rising.snapshot.cells.contains { $0.id == "sober" })
        #expect(!Self.rising.snapshot.cells.contains { $0.id == "above" })
    }

    // MARK: - Nights

    /// One night as the sheet reads it at `now`.
    struct Night {
        let review: NightReview
        let bac: Double
        let now: Date
        let snapshot: NightProgressSnapshot
    }

    /// Sat 5 Dec, 9:10 PM, in the simulator's own time zone, so the times read as written.
    static func time(_ hours: Double) -> Date {
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 12
        parts.day = 5
        parts.hour = 21
        parts.minute = 10
        let start = Calendar.current.date(from: parts) ?? Date(timeIntervalSince1970: 1_796_500_000)
        return start.addingTimeInterval(hours * 3600)
    }

    static var profile: UserProfile {
        var profile = UserProfile()
        profile.weightKg = 80
        profile.sex = .male
        profile.birthYear = 1990
        profile.showCalories = true
        return profile
    }

    static func event(_ id: String, driving: Bool = false) -> NightEvent {
        NightEvent(id: id, userId: nil, name: "Rooftop", startTime: time(0), endTime: nil,
                   drivingMode: driving, bacLimit: nil, targetBAC: nil, notes: nil, aiReport: nil,
                   createdAt: time(0), stomachState: nil, stomachStateTimestamp: nil)
    }

    static func drink(_ id: String, _ type: String, at hours: Double, on night: String,
                      quantity: Int = 1) -> DrinkEntry {
        DrinkEntry(id: id, eventId: night, drinkTypeId: type, timestamp: time(hours), quantity: quantity,
                   comment: nil, volumeOverrideMl: nil, abvOverride: nil)
    }

    /// The night's review, level and snapshot at `now`, as the sheet makes them.
    static func make(_ event: NightEvent, drinks: [DrinkEntry], water: [WaterEntry] = [],
                     food: [FoodEntry] = [], now: Date) -> Night {
        let review = NightReview(event: event, entries: drinks, waters: water, foods: food,
                                 drinkTypes: DrinkType.presets, profile: profile, previousEvents: [], now: now)
        let log = NightLog(event: event, entries: review.entries, water: review.waters, food: review.foods)
        let bac = NightStats.currentBAC(log, drinkTypes: DrinkType.presets, profile: profile, asOf: now)
        let snapshot = NightProgressSnapshot.make(review: review, currentBAC: bac, drinkTypes: DrinkType.presets,
                                                  profile: profile, now: now)
        return Night(review: review, bac: bac, now: now, snapshot: snapshot)
    }

    /// Driving, and well over the limit: seven drinks in two hours, two rounds of two among
    /// them, and a water, 2h 40m in.
    static var driving: Night {
        let id = "driving"
        return make(
            event(id, driving: true),
            drinks: [
                drink("d1", "beer", at: 0.15, on: id),
                drink("d2", "tequila", at: 0.5, on: id, quantity: 2),
                drink("d3", "margarita", at: 1.0, on: id),
                drink("d4", "tequila", at: 1.5, on: id, quantity: 2),
                drink("d5", "beer", at: 2.0, on: id),
            ],
            water: [WaterEntry(id: "w1", eventId: id, timestamp: time(1.1), volumeMl: 250)],
            now: time(2 + 40.0 / 60)
        )
    }

    /// Half an hour in, two drinks close together: still rising, the peak ahead.
    static var rising: Night {
        let id = "rising"
        return make(
            event(id),
            drinks: [drink("r1", "red-wine", at: 0.1, on: id), drink("r2", "red-wine", at: 0.45, on: id)],
            now: time(0.5)
        )
    }

    /// Dinner, then drinks: a full meal and a snack among the drinks and the water.
    static var withFood: Night {
        let id = "food"
        return make(
            event(id),
            drinks: [
                drink("f1", "red-wine", at: 0.3, on: id),
                drink("f2", "red-wine", at: 1.0, on: id),
                drink("f3", "beer", at: 1.8, on: id),
            ],
            water: [WaterEntry(id: "fw", eventId: id, timestamp: time(1.4), volumeMl: 330)],
            food: [
                FoodEntry(id: "meal", eventId: id, type: .fullMeal, timestamp: time(0.1)),
                FoodEntry(id: "snack", eventId: id, type: .snack, timestamp: time(1.6)),
            ],
            now: time(2.2)
        )
    }

    /// Just started, nothing logged.
    static var nothingYet: Night {
        make(event("empty"), drinks: [], now: time(0.2))
    }
}
