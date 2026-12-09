//
//  QuickPicksTests.swift
//  siptrackTests
//

import Testing
import Foundation
@testable import siptrack

// @MainActor: see CeilingCrossingTests.
@MainActor
struct QuickPicksTests {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    private let catalog = ["beer", "red-wine", "tequila", "gin-tonic", "vodka", "whisky"]

    private func ids(
        logged: [(String, TimeInterval)] = [],
        favorites: [String] = [],
        lockScreen: [String] = [],
        catalog: [String]? = nil
    ) -> [String] {
        QuickPicks.ids(
            logged: logged.map { (drinkTypeId: $0.0, timestamp: t0.addingTimeInterval($0.1)) },
            favoriteIds: favorites,
            lockScreenIds: lockScreen,
            catalogIds: catalog ?? self.catalog
        )
    }

    @Test func freshNightFallsBackToCatalogueOrder() {
        #expect(ids() == ["beer", "red-wine", "tequila"])
    }

    @Test func loggedDrinksComeFirstLatestFirst() {
        let result = ids(logged: [("vodka", 0), ("whisky", 60), ("gin-tonic", 30)])
        #expect(result == ["whisky", "gin-tonic", "vodka"])
    }

    @Test func aDrinkLoggedAgainMovesToTheFront() {
        let result = ids(logged: [("vodka", 0), ("whisky", 60), ("vodka", 120)])
        #expect(result == ["vodka", "whisky", "beer"])
    }

    @Test func favouritesThenLockScreenChoiceFillAfterLoggedDrinks() {
        let result = ids(logged: [("whisky", 0)], favorites: ["gin-tonic"], lockScreen: ["vodka", "beer"])
        #expect(result == ["whisky", "gin-tonic", "vodka"])
    }

    @Test func lockScreenChoiceKeepsTheUsersOrder() {
        // The old lock-screen code filtered the catalogue, so it showed these in
        // catalogue order (beer, tequila, vodka) instead of the order chosen.
        #expect(ids(lockScreen: ["vodka", "tequila", "beer"]) == ["vodka", "tequila", "beer"])
    }

    @Test func eachDrinkAppearsOnce() {
        let result = ids(logged: [("beer", 0)], favorites: ["beer", "vodka"], lockScreen: ["vodka", "beer"])
        #expect(result == ["beer", "vodka", "red-wine"])
    }

    @Test func deletedDrinksAreSkippedAndTheRowStillFills() {
        // A logged or chosen custom drink that no longer exists in the catalogue.
        let result = ids(logged: [("custom-gone", 0)], favorites: ["also-gone"], lockScreen: ["vodka"])
        #expect(result == ["vodka", "beer", "red-wine"])
    }

    @Test func sameSecondTiesBreakById() {
        #expect(ids(logged: [("whisky", 0), ("vodka", 0)]) == ["vodka", "whisky", "beer"])
    }

    @Test func shortCatalogueReturnsWhatExists() {
        #expect(ids(catalog: ["beer"]) == ["beer"])
        #expect(ids(catalog: []).isEmpty)
    }
}

struct QuickPickPlacesTests {
    @Test func loggingADrinkOnTheRowMovesNothing() {
        // Whiskey logged: it is the latest, but its button stays where the thumb is.
        let row = ["beer", "red-wine", "whisky"]
        #expect(QuickPicks.steady(previous: row, picks: ["whisky", "beer", "red-wine"]) == row)
    }

    @Test func aNewDrinkTakesThePlaceOfTheOneThatLeft() {
        // Vodka from All drinks pushes red wine, the oldest, off the row.
        let result = QuickPicks.steady(previous: ["beer", "red-wine", "whisky"],
                                       picks: ["vodka", "whisky", "beer"])
        #expect(result == ["beer", "vodka", "whisky"])
    }

    @Test func twoNewDrinksFillThePlacesInPickOrder() {
        let result = QuickPicks.steady(previous: ["beer", "red-wine", "whisky"],
                                       picks: ["vodka", "gin-tonic", "whisky"])
        #expect(result == ["vodka", "gin-tonic", "whisky"])
    }

    @Test func noRowBeforeTakesThePicksAsTheyAre() {
        #expect(QuickPicks.steady(previous: [], picks: ["whisky", "beer", "red-wine"])
                == ["whisky", "beer", "red-wine"])
        // A shorter catalogue since: start again from the picks.
        #expect(QuickPicks.steady(previous: ["beer", "red-wine", "whisky"], picks: ["beer"]) == ["beer"])
    }
}

// @MainActor: see CeilingCrossingTests.
@MainActor
struct NightGlassFillTests {
    @Test func everyLevelGetsTheSameHeight() {
        let band = 1.0 / Double(IntoxicationStage.all.count)
        for (index, level) in IntoxicationStage.all.enumerated() {
            let middle = (level.minBAC + level.maxBAC) / 2
            #expect(abs(IntoxicationStage.glassFill(for: middle) - (Double(index) + 0.5) * band) < 0.000_001)
        }
    }

    @Test func emptyWhenSoberAndNeverOverFull() {
        #expect(IntoxicationStage.glassFill(for: 0) == 0)
        #expect(IntoxicationStage.glassFill(for: .nan) == 0)
        #expect(IntoxicationStage.glassFill(for: 0.9) == 1)
    }
}
