//
//  CoachGoalsDrinksTests.swift
//  siptrackTests
//

import Foundation
import Testing
@testable import siptrack

/// How Coach, Goals and Drinks turn their data into what the screens say.
@MainActor
struct CoachFormatTests {
    @Test func takesTheFirstSentenceAsTheHeadline() {
        let split = CoachFormat.firstSentence(of: "A lighter week. Keep the water, and 0.05% stays far.")
        #expect(split.sentence == "A lighter week.")
        #expect(split.rest == "Keep the water, and 0.05% stays far.")
        #expect(CoachFormat.firstSentence(of: "Only one sentence").rest == nil)
        #expect(CoachFormat.firstSentence(of: "Peak 0.094% at 1 a.m.").sentence == "Peak 0.094% at 1 a.m.")
        let abbreviated = CoachFormat.firstSentence(of: "3 U.S. standard drinks by 1 a.m. on Friday. Then water.")
        #expect(abbreviated.sentence == "3 U.S. standard drinks by 1 a.m. on Friday.")
        #expect(abbreviated.rest == "Then water.")
    }

    @Test func leadsWithTheOverallSectionAndListsTheRest() {
        let body = CoachFormat.body(of: CoachReportParser.parse(CoachSamples.weeklyText))
        #expect(body.headline == "A lighter week, and your slowest pace yet.")
        #expect(body.summary?.hasPrefix("Keep the water") == true)
        #expect(body.sections.map(\.title) == ["Health context", "Nutrition & metabolism", "Behavior"])
    }

    @Test func leadsWithTheFirstSectionWhenThereIsNoOverall() {
        let body = CoachFormat.body(of: CoachReportParser.parse("HEALTH CONTEXT: One night. Easy.\n\nBEHAVIORAL INSIGHT: Water."))
        #expect(body.headline == "One night.")
        #expect(body.summary == "Easy.")
        #expect(body.sections.map(\.title) == ["Behavior"])
        #expect(CoachFormat.body(of: []).headline == nil)
    }

    @Test func dropsTheNutritionSectionWithCaloriesOff() {
        let sections = CoachReportParser.parse(CoachSamples.weeklyText, showsCalories: false)
        #expect(!sections.contains { $0.kind == .nutrition })
    }

    @Test func writesPeriodsAndNights() {
        #expect(CoachFormat.week(start: CoachSamples.date(2026, 11, 30), end: CoachSamples.date(2026, 12, 7))
            == "Nov 30 – Dec 6")
        #expect(CoachFormat.month(CoachSamples.date(2026, 11, 1)) == "November 2026")
        #expect(CoachFormat.comparisonTitle("Wedding", nil) == "Wedding vs Deleted night")
        #expect(CoachFormat.nightTitle("Wedding", start: CoachSamples.date(2026, 12, 5, 21)) == "Wedding · Sat 5")
        let start = CoachSamples.date(2026, 12, 5, 21)
        #expect(CoachFormat.nightDetail(drinks: 7, start: start, end: start.addingTimeInterval(5.5 * 3600))
            == "7 drinks · 5h 30m")
        #expect(CoachFormat.nightDetail(drinks: 1, start: start, end: nil) == "1 drink")
    }

    @Test func givesEachReportItsStateNewestFirst() {
        let snapshot = CoachSnapshot.make(
            reports: CoachSamples.reports, events: CoachSamples.events, generatingIds: ["w-49"], failedIds: ["m-11"],
            showsCalories: true, reportsEnabled: true,
            facts: { _ in CoachSnapshot.NightFacts(drinks: 4, peak: 0.07) }
        )
        #expect(snapshot.weekly.map(\.id) == ["w-49", "w-48"])
        #expect(snapshot.weekly[0].status == .writing)
        #expect(snapshot.weekly[0].canCancel)
        #expect(snapshot.weekly[1].status == .ready)
        #expect(!snapshot.weekly[1].canCancel)
        #expect(snapshot.monthly[0].status == .failed)
        #expect(snapshot.comparisons[0].period == "Wedding vs Night Out")
        #expect(snapshot.comparisons[0].nights.map(\.peak) == ["0.070%", "0.070%"])
        #expect(snapshot.report(id: "c-0")?.nights.count == 2)
    }

    @Test func picksTwoNightsInTurn() {
        var pick = ComparisonPick()
        pick.tap("a")
        pick.tap("b")
        #expect(pick == ComparisonPick(a: "a", b: "b"))
        #expect(pick.isComplete)
        pick.tap("c")
        #expect(pick == ComparisonPick(a: "c", b: "b"))
        pick.tap("b")
        #expect(pick.letter(for: "c") == "A")
        #expect(pick.letter(for: "b") == nil)
        #expect(!pick.isComplete)
    }
}

@MainActor
struct GoalFormatTests {
    @Test func saysHowAGoalStands() {
        #expect(GoalFormat.status(.active, daysLeft: 5) == "5 days left")
        #expect(GoalFormat.status(.active, daysLeft: 1) == "1 day left")
        #expect(GoalFormat.status(.active, daysLeft: 0) == "Ends today")
        #expect(GoalFormat.status(.completed, daysLeft: 0) == "Completed")
        #expect(GoalFormat.status(.failed, daysLeft: 0) == "Failed")
    }

    @Test func stepsTheTargetInsideItsRange() {
        #expect(GoalFormat.stepped(10, by: 1, for: .maxDrinksPerWeek) == 11)
        #expect(GoalFormat.stepped(50, by: 1, for: .maxDrinksPerWeek) == nil)
        #expect(GoalFormat.stepped(1, by: -1, for: .maxDrinksPerWeek) == nil)
        #expect(abs((GoalFormat.stepped(0.01, by: -1, for: .maxMonthlyAvgBAC) ?? 0) - 0.005) < 0.000_001)
        #expect(GoalFormat.stepped(0.005, by: -1, for: .maxMonthlyAvgBAC) == nil)
    }

    @Test func writesTargets() {
        #expect(GoalFormat.value(1500, for: .maxCaloriesPerWeek) == "1500 cal")
        #expect(GoalFormat.value(0.05, for: .maxMonthlyAvgBAC) == "0.050%")
        #expect(GoalFormat.value(10, for: .maxDrinksPerWeek) == "10")
        #expect(GoalFormat.presets(.dryWeek).isEmpty)
    }

    @Test func leavesTheCalorieGoalOutWhenCaloriesAreOff() {
        #expect(GoalFormat.suggestions(showsCalories: false).count == 3)
        #expect(GoalFormat.suggestions(showsCalories: true).count == 4)
    }

    @Test func aPopularGoalOpensNewGoalOnItsKindAndTarget() {
        let picks = GoalFormat.suggestions(showsCalories: true).map { "\($0.type.rawValue) \($0.target)" }
        #expect(picks == ["max_drinks_per_week 10.0", "max_nights_per_month 3.0",
                          "max_calories_per_week 1200.0", "max_monthly_avg_bac 0.05"])
    }

    @Test func turnsProgressIntoARow() {
        let rows = CoachSamples.challenges.map {
            GoalRow(ChallengeUtils.progress(challenge: $0, events: CoachSamples.events, entries: CoachSamples.entries, foods: [],
                                            drinkTypes: DrinkType.presets, profile: UserProfile()))
        }
        let dry = rows.first { $0.id == "g-dry" }
        #expect(dry?.tone == .met)
        #expect(dry?.percent == nil)
        #expect(rows.first { $0.id == "g-week" }?.tone == .active)
        #expect(rows.allSatisfy { (0...1).contains($0.fraction) })
    }
}

@MainActor
struct DrinkFormTests {
    @Test func startsANewDrinkFromACanOfBeer() {
        let values = DrinkFormValues(existing: nil, suggestedName: "Paloma")
        #expect(values.name == "Paloma")
        #expect(values.volume == "355")
        #expect(values.minutes == "20")
        #expect(values.isValid)
        #expect(!DrinkFormValues(existing: nil).isValid)
    }

    @Test func savesWhatWasTyped() {
        var values = DrinkFormValues(existing: CoachSamples.custom[0])
        #expect(values.icon == "sun.max.fill")
        values.minutes = "0"
        #expect(!values.isValid)
        values.minutes = "30"
        let saved = values.drinkType(id: "x", isPreset: false)
        #expect(saved.icon == "sunny")
        #expect(saved.colorHex == "#FF6B81")
        #expect(saved.defaultDrinkingDurationMinutes == 30)
        #expect(saved.defaultVolumeMl == 300)
    }

    /// All but "flask": the drink stores it as "flask", which today's catalog draws as
    /// "flask.fill", the same as the icon beside it.
    @Test func mapsEveryIconToOneTheDrinkStores() {
        for icon in DrinkFormValues.iconNames.map(\.symbol) where icon != "flask" {
            let stored = DrinkFormValues.internalIcon(from: icon)
            var drink = DrinkType.presets[0]
            drink.icon = stored
            #expect(drink.sfSymbol == icon, "\(icon) comes back as \(drink.sfSymbol)")
        }
    }

    @Test func saysWhereTheNumbersCameFrom() {
        #expect(DrinkFormValues.lookupNote(copiedFrom: "Beer", quantity: 1, lookupsLeft: 3)
            == "Copied from your “Beer”. No lookup used.")
        #expect(DrinkFormValues.lookupNote(copiedFrom: nil, quantity: 2, lookupsLeft: 1)
            == "Estimated — check the numbers below before saving. You said 2 servings — tap the drink that many times to log them. 1 autofill left this month.")
    }

    @Test func filtersTheList() {
        let all = DrinkType.mergedWith(custom: CoachSamples.custom)
        let favorites = DrinkRowItem.rows(all, filter: .favorites, favorites: ["custom-paloma"], showsCalories: true)
        #expect(favorites.map(\.id) == ["custom-paloma"])
        #expect(favorites[0].detail == "8.0% · 300 ml · 190 cal")
        let beer = DrinkRowItem.rows(all, filter: .beer, favorites: [], showsCalories: false)
        #expect(beer.contains { $0.id == "beer" })
        #expect(beer.allSatisfy { !$0.detail.contains("cal") })
    }
}
