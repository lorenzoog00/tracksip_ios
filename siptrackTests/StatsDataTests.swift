//
//  StatsDataTests.swift
//  siptrackTests
//

import Foundation
import Testing
@testable import siptrack

/// The numbers Stats, Compare and the Calendar work out and how they write them.
@MainActor
struct StatsDataTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 21) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private static func night(_ id: String, _ start: Date, finished: Bool = true) -> NightEvent {
        NightEvent(id: id, userId: "u", name: nil, startTime: start,
                   endTime: finished ? start.addingTimeInterval(3 * 3600) : nil, drivingMode: false,
                   bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
    }

    private static func drink(_ night: String, _ n: Int, quantity: Int = 1) -> DrinkEntry {
        DrinkEntry(id: "\(night)-\(n)", eventId: night, drinkTypeId: "beer", timestamp: Date(),
                   quantity: quantity, comment: nil, volumeOverrideMl: nil, abvOverride: nil)
    }

    private static func period(_ label: String, nights: Int, average: Double) -> PeriodStats {
        var stats = PeriodStats(label: label, from: Date(), to: Date())
        stats.totalEvents = nights
        stats.avgDrinksPerNight = average
        return stats
    }

    @Test func writesAChangeWithItsArrow() {
        #expect(StatsFormat.change(3) == "↑ 3")
        #expect(StatsFormat.change(-1.5) == "↓ 1.5")
        #expect(StatsFormat.change(0.01) == "=")
    }

    @Test func writesAChangeLikeTheNumbersOfItsRow() {
        #expect(StatsFormat.change(-21023.9, .whole) == "↓ 21,024")
        #expect(StatsFormat.change(-2788.4, .grams) == "↓ 2,788 g")
        #expect(StatsFormat.change(0.073 - 0.121, .bac) == "↓ 0.048")
        #expect(StatsFormat.change(0.0002, .bac) == "=")
        #expect(StatsFormat.change(0.3, .whole) == "=")
    }

    @Test func comparesTheAveragesOfTwoPeriods() {
        let last = Self.period("Last Month", nights: 3, average: 5.1)
        let this = Self.period("This Month", nights: 2, average: 4.2)
        #expect(StatsFormat.comparison(a: last, b: this) == "18% lighter than Last Month (5.1)")
        #expect(StatsFormat.comparisonSymbol(a: last, b: this) == "arrow.down")
        #expect(StatsFormat.comparison(a: last, b: last) == "Same pace both periods")
        let none = Self.period("This Week", nights: 0, average: 0)
        #expect(StatsFormat.comparison(a: none, b: none) == "No data yet — start tracking!")
        #expect(StatsFormat.comparisonSymbol(a: none, b: none) == nil)
        #expect(StatsFormat.perNight(none) == "—")
    }

    @Test func writesTheAverageLevelWithItsStage() {
        #expect(BACFormat.percent(0.0821) == "0.082%")
        #expect(StatsFormat.averageDetail(bac: 0.082, nights: 46) == "Impaired · across 46 nights")
        #expect(StatsFormat.averageDetail(bac: 0.03, nights: 1) == "Buzzed · across 1 night")
        #expect(StatsFormat.dayName("Fri") == "Friday")
    }

    @Test func countsEachNightsDrinksByQuantity() {
        let drinks = StatsTrends.drinksByNight([Self.drink("a", 0), Self.drink("a", 1, quantity: 2), Self.drink("b", 0)])
        #expect(drinks == ["a": 3, "b": 1])
    }

    @Test func averagesTheNightsOfEachWeekday() {
        // Fri 4 Dec and Fri 11 Dec 2026, and a night still going on Sat 12 Dec.
        let events = [Self.night("a", Self.date(2026, 12, 4)), Self.night("b", Self.date(2026, 12, 11)),
                      Self.night("c", Self.date(2026, 12, 12), finished: false)]
        let entries = [Self.drink("a", 0), Self.drink("a", 1), Self.drink("a", 2),
                       Self.drink("b", 0), Self.drink("c", 0)]
        let days = StatsTrends.dayOfWeek(events: events, entries: entries, calendar: Self.calendar)
        #expect(days.map(\.label) == ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"])
        let friday = days[4]
        #expect(friday.value == 2 && friday.nights == 2)
        #expect(days[5].nights == 0)
        #expect(StatsTrends.topDay(days)?.label == "Fri")
    }

    @Test func countsTheLastEightWeeks() {
        let now = Self.date(2026, 12, 16, hour: 12)
        let events = [Self.night("a", Self.date(2026, 12, 15)), Self.night("b", Self.date(2026, 10, 1))]
        let entries = [Self.drink("a", 0), Self.drink("a", 1), Self.drink("b", 0)]
        let weeks = StatsTrends.weekly(events: events, entries: entries, now: now, calendar: Self.calendar)
        #expect(weeks.count == 8)
        #expect(weeks.last?.value == 2)
        #expect(weeks.dropLast().allSatisfy { $0.value == 0 })
        #expect(StatsTrends.activeAverage(weeks) == 2)
    }

    @Test func buildsTheTableOfTwoPeriods() {
        var a = Self.period("A", nights: 2, average: 3)
        a.totalDrinks = 6
        a.totalAlcoholG = 80
        var b = Self.period("B", nights: 3, average: 3)
        b.totalDrinks = 9
        b.totalAlcoholG = 120
        b.avgMeanBAC = 0.051
        let rows = CompareTable.rows(a: a, b: b, showsCalories: false)
        #expect(rows.map(\.id) == ["nights", "drinks", "average", "alcohol", "bac"])
        #expect(rows[1] == CompareRow(id: "drinks", label: "Total drinks", a: "6", b: "9", change: "↑ 3"))
        #expect(rows[2].change == "=")
        #expect(rows[3].a == "80 g" && rows[3].b == "120 g")
        #expect(rows[4].a == "—" && rows[4].b == "0.051%")
        #expect(CompareTable.rows(a: a, b: b, showsCalories: true).contains { $0.id == "calories" })
    }

    @Test func keepsTheSixMostDrunkTypes() {
        let types = (1...8).map { (name: "T\($0)", count: 10 - $0) }
        let rows = MonthlySection.typeRows(types)
        #expect(rows.count == 6)
        #expect(rows.first?.fraction == 1 && rows.first?.value == "×9")
    }

    @Test func laysAMonthOutFromMonday() {
        // December 2026 starts on a Tuesday and has 31 days.
        let cells = CalendarSnapshot.grid(month: Self.date(2026, 12, 10), calendar: Self.calendar)
        #expect(cells.count == 35)
        #expect(cells[0] == nil)
        #expect(cells[1].map { Self.calendar.component(.day, from: $0) } == 1)
        #expect(cells[31].map { Self.calendar.component(.day, from: $0) } == 31)
        #expect(cells[32...].allSatisfy { $0 == nil })
    }

    @Test func totalsTheMonthAndOpensTheDay() {
        let events = [Self.night("a", Self.date(2026, 12, 4)), Self.night("b", Self.date(2026, 12, 11)),
                      Self.night("c", Self.date(2026, 11, 30))]
        let facts = CalendarNightFacts(
            drinks: { ["a": 4, "b": 1, "c": 7][$0] ?? 0 },
            calories: { _ in 300.6 },
            peakBAC: { ["a": 0.08, "b": 0, "c": 0.2][$0.id] ?? 0 },
            hasMedia: { _ in false }
        )
        let snapshot = CalendarSnapshot.make(
            month: Self.date(2026, 12, 1), selectedDay: Self.date(2026, 12, 4, hour: 9), events: events,
            facts: facts, showsCalories: true, today: Self.date(2026, 12, 16), calendar: Self.calendar
        )
        #expect(snapshot.stats.map(\.value) == ["2", "5", "601", "0.080%"])
        #expect(snapshot.selectedNights.count == 1)
        #expect(snapshot.selectedNights.first?.detail == "4 drinks · 300 cal")
        #expect(snapshot.selectedNights.first?.hasStory == true)
        let days = snapshot.cells.compactMap { $0 }
        #expect(days.first { $0.number == "4" }?.peakBAC == 0.08)
        #expect(days.first { $0.number == "11" }?.hasNights == true)
        #expect(days.first { $0.number == "5" }?.hasNights == false)
        #expect(days.first { $0.number == "16" }?.isToday == true)
        #expect(days.filter(\.isSelected).map(\.number) == ["4"])
        #expect(CalendarSnapshot.stats([], facts: facts, showsCalories: true).isEmpty)
    }

    /// Another month never lists the nights of a day left open in this one; back here it does.
    @Test func anOpenDayShowsOnlyInItsOwnMonth() {
        let open = Self.date(2026, 12, 4)
        let facts = CalendarNightFacts(drinks: { _ in 2 }, calories: { _ in 0 }, peakBAC: { _ in 0.05 },
                                       hasMedia: { _ in false })
        func snapshot(month: Date) -> CalendarSnapshot {
            CalendarSnapshot.make(month: month, selectedDay: open, events: [Self.night("a", open)],
                                  facts: facts, showsCalories: false, today: open, calendar: Self.calendar)
        }
        let november = snapshot(month: Self.date(2026, 11, 4))
        #expect(november.selectedDay == nil)
        #expect(november.selectedNights.isEmpty)
        #expect(snapshot(month: Self.date(2026, 12, 20)).selectedDay == open)
        #expect(snapshot(month: Self.date(2026, 12, 20)).selectedNights.map(\.id) == ["a"])
    }

    /// Stats' and Goals' mean BAC count a night's food and stomach as its Summary does.
    @Test func theMeanBACIsTheSummarysWithTheNightsFood() {
        let start = Self.date(2026, 12, 5)
        let night = NightEvent(id: "n", userId: "me", name: nil, startTime: start,
                               endTime: start.addingTimeInterval(4 * 3600), drivingMode: false,
                               bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
        let drinks = (0..<4).map {
            DrinkEntry(id: "d\($0)", eventId: "n", drinkTypeId: "beer",
                       timestamp: start.addingTimeInterval(600 + Double($0) * 1200), quantity: 1)
        }
        let food = [FoodEntry(id: "meal", eventId: "n", type: .fullMeal, timestamp: start)]
        let profile = UserProfile()
        let review = NightReview(event: night, entries: drinks, waters: [], foods: food,
                                 drinkTypes: DrinkType.presets, profile: profile, previousEvents: [])
        let summary = NightStats.meanBAC(review.log, drinkTypes: DrinkType.presets, profile: profile)
        let drinksOnly = NightStats.meanBAC(NightLog(night, from: drinks), drinkTypes: DrinkType.presets, profile: profile)
        #expect(summary > 0)
        #expect(summary < drinksOnly)

        let stats = AnalyticsEngine.allTime(events: [night], entries: drinks, foods: food,
                                            drinkTypes: DrinkType.presets, profile: profile)
        #expect(stats.avgMeanBAC == summary)
        let goal = Challenge(id: "g", type: .maxMonthlyAvgBAC, target: 0.08, startDate: start.addingTimeInterval(-86_400),
                             endDate: start.addingTimeInterval(86_400), createdAt: start, completed: false)
        let progress = ChallengeUtils.progress(challenge: goal, events: [night], entries: drinks, foods: food,
                                               drinkTypes: DrinkType.presets, profile: profile)
        #expect(progress.current == summary)
    }

    // MARK: - Weeks in a row

    @Test func weeksInARowRunAcrossTheNewYear() {
        // Fridays: 19 and 26 December 2025, 2 January 2026, and one two weeks earlier.
        let run = [Self.night("a", Self.date(2025, 12, 19)), Self.night("b", Self.date(2025, 12, 26)),
                   Self.night("c", Self.date(2026, 1, 2)), Self.night("d", Self.date(2026, 1, 3))]
        #expect(AnalyticsEngine.weeklyStreak(events: run) == 3)
        #expect(AnalyticsEngine.weeklyStreak(events: run + [Self.night("e", Self.date(2025, 12, 5))]) == 3)
        #expect(AnalyticsEngine.weeklyStreak(events: []) == 0)
    }
}
