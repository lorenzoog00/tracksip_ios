//
//  OnboardingRulesTests.swift
//  siptrackTests
//

import Testing
@testable import siptrack

/// The body step's fields and what they save, and the Getting Started checklist's progress.
@MainActor
struct OnboardingRulesTests {

    // MARK: - "About you"

    @Test func continueNeedsAWeightAndReadableOptionalFields() {
        var entry = AboutYouEntry()
        #expect(!entry.isValid(currentYear: 2026))
        entry.weight = "72,5"
        #expect(entry.isValid(currentYear: 2026))
        entry.height = "18"
        #expect(!entry.isValid(currentYear: 2026))
        entry.height = ""
        entry.birthYear = "2026"
        #expect(!entry.isValid(currentYear: 2026))
    }

    @Test func aFieldNamesItsProblemOnlyOnceSomethingIsTyped() {
        var entry = AboutYouEntry()
        #expect(entry.problem(with: .weight, currentYear: 2026) == nil)
        entry.weight = "7"
        #expect(entry.problem(with: .weight, currentYear: 2026) == "Enter a weight between 30 and 300 kg.")
        entry.height = "300"
        #expect(entry.problem(with: .height, currentYear: 2026) == "Enter a height between 100 and 250 cm.")
        entry.birthYear = "95"
        #expect(entry.problem(with: .birthYear, currentYear: 2026) == "Enter a year like 1995.")
        entry.birthYear = "1995"
        #expect(entry.problem(with: .birthYear, currentYear: 2026) == nil)
    }

    @Test func theEntryWritesOnlyWhatWasGiven() {
        var profile = UserProfile()
        profile.heightCm = 160
        var entry = AboutYouEntry()
        entry.sex = .female
        entry.weight = "61"
        entry.birthYear = "1990"
        entry.write(to: &profile, currentYear: 2026)
        #expect(profile.sex == .female)
        #expect(profile.weightKg == 61)
        #expect(profile.heightCm == 160)
        #expect(profile.birthYear == 1990)
    }

    @Test func anEntryWithoutAWeightWritesNothing() {
        var profile = UserProfile()
        var entry = AboutYouEntry()
        entry.sex = .female
        entry.height = "170"
        entry.write(to: &profile, currentYear: 2026)
        #expect(profile.sex == .male)
        #expect(profile.heightCm == nil)
    }

    // MARK: - Getting Started

    @Test func checkingOffAStepOpensTheNextOneLeft() {
        let result = SetupStep.checkingOff(.water, in: 0, showsCalories: true)
        #expect(result.progress == SetupStep.water.flag)
        #expect(result.next == .calories)
        #expect(!result.finishedList)
    }

    @Test func theLastStepCheckedOffFinishesTheList() {
        let allButOne = SetupStep.steps(showsCalories: false)
            .filter { $0 != .logDrink }
            .reduce(0) { $0 | $1.flag }
        let result = SetupStep.checkingOff(.logDrink, in: allButOne, showsCalories: false)
        #expect(result.next == nil)
        #expect(result.finishedList)
        // Checking off a step again on a finished list is not a second celebration.
        #expect(!SetupStep.checkingOff(.water, in: result.progress, showsCalories: false).finishedList)
    }
}
