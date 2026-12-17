//
//  NightProgressTests.swift
//  siptrackTests
//

import Foundation
import Testing
@testable import siptrack

/// The night in progress and the night's Summary read the same numbers: for the same logs at
/// the same moment, a night still on and the same night closed then show the same cells.
@MainActor
struct NightProgressTests {
    private static let start = Date(timeIntervalSince1970: 1_796_500_000)

    private static func at(_ hours: Double) -> Date { start.addingTimeInterval(hours * 3600) }

    private static var profile: UserProfile {
        var profile = UserProfile()
        profile.weightKg = 80
        profile.sex = .male
        profile.birthYear = 1990
        profile.showCalories = true
        return profile
    }

    private static func night(end: Date? = nil, driving: Bool = false) -> NightEvent {
        NightEvent(id: "n", userId: nil, name: "Rooftop", startTime: start, endTime: end,
                   drivingMode: driving, bacLimit: nil, targetBAC: nil, notes: nil, aiReport: nil,
                   createdAt: start, stomachState: nil, stomachStateTimestamp: nil)
    }

    private static let drinks = [
        DrinkEntry(id: "a", eventId: "n", drinkTypeId: "beer", timestamp: at(0.2), quantity: 1,
                   comment: nil, volumeOverrideMl: nil, abvOverride: nil),
        DrinkEntry(id: "b", eventId: "n", drinkTypeId: "margarita", timestamp: at(1.1), quantity: 1,
                   comment: nil, volumeOverrideMl: 300, abvOverride: nil),
        DrinkEntry(id: "c", eventId: "n", drinkTypeId: "tequila", timestamp: at(2.0), quantity: 2,
                   comment: nil, volumeOverrideMl: nil, abvOverride: nil),
    ]
    private static let water = [WaterEntry(id: "w", eventId: "n", timestamp: at(1.5), volumeMl: 250)]

    private static func review(_ event: NightEvent, now: Date) -> NightReview {
        NightReview(event: event, entries: drinks, waters: water, foods: [], drinkTypes: DrinkType.presets,
                    profile: profile, previousEvents: [], now: now)
    }

    private static func progress(at now: Date, driving: Bool = false) -> NightProgressSnapshot {
        NightProgressSnapshot.make(review: review(night(driving: driving), now: now), currentBAC: 0.05,
                                   drinkTypes: DrinkType.presets, profile: profile, now: now)
    }

    private static func summary(closedAt end: Date) -> SummarySnapshot {
        let event = night(end: end)
        return SummarySnapshot.make(event: event, review: review(event, now: end.addingTimeInterval(5 * 3600)),
                                    drinkTypes: DrinkType.presets, morning: .hidden, story: nil)
    }

    @Test func showsTheSummarysCellsForTheSameMoment() {
        let now = Self.at(2.5)
        let live = Self.progress(at: now)
        let closed = Self.summary(closedAt: now)
        let common = live.cells.filter { $0.id != "peak" }
        #expect(common == closed.stats)
        #expect(common.map(\.id) == ["drinks", "duration", "water", "calories", "standard", "pace"])
    }

    @Test func showsTheSummarysPeak() throws {
        let now = Self.at(2.5)
        let peak = try #require(Self.progress(at: now).cells.first)
        let summaryPeak = try #require(Self.summary(closedAt: now).peak)
        #expect(peak.id == "peak")
        #expect(peak.value == summaryPeak.value)
        #expect(peak.tone == .alcohol)
    }

    @Test func drawsTheSummarysCurve() throws {
        let now = Self.at(2.5)
        let live = try #require(Self.progress(at: now).curve)
        let closed = try #require(Self.summary(closedAt: now).curve)
        #expect(live.start == closed.start)
        #expect(live.end == closed.end)
        #expect(live.drinks == closed.drinks)
        #expect(live.values.map { $0.value } == closed.values.map { $0.value })
    }

    @Test func countsWhatWasLoggedUpToNow() {
        let live = Self.progress(at: Self.at(1.2))
        let drinks = live.cells.first { $0.id == "drinks" }
        let water = live.cells.first { $0.id == "water" }
        #expect(drinks?.value == "2")
        #expect(water?.value == "0")
        #expect(live.timeline.map(\.id) == ["drink-a", "drink-b"])
    }

    @Test func addsTheDrivingCellsAfterTheSummarys() {
        let live = Self.progress(at: Self.at(2.5), driving: true)
        #expect(live.cells.map(\.id) == ["peak", "drinks", "duration", "water", "calories", "standard", "pace",
                                         "sober", "above"])
    }

    @Test func readsTheReviewsNumbersFromNightStats() {
        let review = Self.review(Self.night(), now: Self.at(2.5))
        #expect(review.drinkCount == NightStats.totalDrinks(Self.drinks))
        #expect(review.drinkCount == 4)
        #expect(review.calories == NightStats.totalCalories(Self.drinks, drinkTypes: DrinkType.presets))
        #expect(review.minutesPerDrink == NightStats.minutesPerDrink(Self.drinks))
        #expect(review.peak?.bac == NightStats.peak(review.timeline)?.bac)
    }

    @Test func spacesDrinksFromTheFirstToTheLast() {
        let reversed = Array(Self.drinks.reversed())
        // 1.8 h from the first to the last, over three gaps between four drinks.
        let minutes = NightStats.minutesPerDrink(reversed) ?? 0
        #expect(abs(minutes - 36) < 0.001)
        #expect(NightStats.minutesPerDrink(Array(Self.drinks.prefix(1))) == nil)
    }

    @Test func listsDrinksAndWaterInOrderWithTheirGaps() {
        let live = Self.progress(at: Self.at(2.5))
        #expect(live.timeline.map(\.id) == ["drink-a", "drink-b", "water-w", "drink-c"])
        #expect(live.timeline[1].subtitle.contains("54 min later"))
        #expect(live.timeline[2].value == "250 mL")
        #expect(live.timeline[3].title == "Tequila ×2")
        #expect(live.timeline.allSatisfy { $0.kind == .water || $0.value.hasPrefix("+") })
    }

    @Test func namesWhereTheLevelIsHeading() {
        let now = Self.at(3)
        let peak = BACDataPoint(date: Self.at(2), bac: 0.08)
        let ahead = [BACDataPoint(date: now, bac: 0.05), BACDataPoint(date: Self.at(3.5), bac: 0.07)]
        #expect(NightProgressSnapshot.phase(current: 0.05, projection: ahead, peak: peak, now: now) == .rising)
        let falling = NightProgressSnapshot.phase(current: 0.05, projection: [], peak: peak, now: now)
        #expect(falling == .falling(belowPeak: 0.08 - 0.05))
        #expect(falling.line == "Falling · 0.030% under the peak")
        #expect(NightProgressSnapshot.phase(current: 0.078, projection: [], peak: peak, now: now) == .atPeak)
        #expect(NightProgressSnapshot.phase(current: 0, projection: [], peak: nil, now: now) == .zero)
    }

    @Test func offersRemovalOnlyWhileTheNightIsOn() {
        #expect(Self.progress(at: Self.at(2.5)).canRemove)
        let closed = Self.night(end: Self.at(2.5))
        let ended = NightProgressSnapshot.make(review: Self.review(closed, now: Self.at(3)), currentBAC: 0.04,
                                               drinkTypes: DrinkType.presets, profile: Self.profile, now: Self.at(3))
        #expect(!ended.canRemove)
    }

    @Test func writesTheNumbersOnce() {
        #expect(NightFormat.bac(0.0941) == "0.094%")
        #expect(NightFormat.decimal(2.44) == "2.4")
        #expect(NightReview.label(Self.drinks[2], drinkTypes: DrinkType.presets) == "Tequila ×2")
        #expect(NightReview.label(Self.drinks[0], drinkTypes: []) == "Drink")
    }
}
