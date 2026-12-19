//
//  RecoveryPlanModelTests.swift
//  siptrackTests
//

import Foundation
import Testing
@testable import siptrack

/// How a stored morning plan becomes what its screen shows, and where its ticks are kept.
@MainActor
struct RecoveryPlanModelTests {
    @Test func typicalPlanHasEverySection() {
        let model = RecoveryPlanModel.make(RecoverySamples.typical, ticked: [])
        #expect(model.label == MorningPlanDisplay.planLabel)
        #expect(!model.isRecoveryMode)
        #expect(model.symptoms == ["🤕 Headache", "😴 Wrecked"])
        #expect(model.sections.map(\.title) == ["Right now", "BREAKFAST · AROUND 10:30", "Today"])
        #expect(model.sections[0].items.map(\.picture) == [.symbol("drop.fill"), .symbol("pills.fill")])
        #expect(model.sections[1].items.first?.picture == .photo(nil, placeholder: "fork.knife"))
        #expect(model.sections[1].note == "Stomach off? Plain toast and broth instead.")
        #expect(model.sections[2].items.map(\.title) == ["20-min walk", "Nap before 3"])
        #expect(model.skip?.title == "Hair of the dog")
        #expect(model.safetyLines.isEmpty)
    }

    @Test func heavyNightWithNauseaIsRecoveryMode() {
        let model = RecoveryPlanModel.make(RecoverySamples.recoveryMode, ticked: [])
        #expect(model.isRecoveryMode)
        #expect(model.label == MorningPlanDisplay.recoveryModeLabel)
        #expect(model.sections[1].title == MorningPlanDisplay.firstFoodTitle)
        #expect(model.sections[1].note == "Can't face it yet? Plain toast and broth instead.")
        #expect(model.safetyLines == [MorningPlanDisplay.dontDriveLine, MorningPlanDisplay.medicalHelpLine])
    }

    @Test func shortPlanLeavesOutWhatIsMissing() {
        let model = RecoveryPlanModel.make(RecoverySamples.short, ticked: [])
        #expect(model.sections.map(\.title) == ["BREAKFAST", "Today"])
        #expect(model.sections[0].note == nil)
        #expect(model.sections[1].items.count == 1)
        #expect(model.skip == nil)
    }

    @Test func itemsCarryTheirTickKeyAndState() {
        let record = RecoverySamples.typical
        let walk = MorningPlanDisplay.tickKey(eventId: record.id, item: "sample-walk")
        let water = MorningPlanDisplay.tickKey(eventId: record.id, item: "Big glass of water + electrolytes")
        let model = RecoveryPlanModel.make(record, ticked: [walk])
        let items = model.sections.flatMap(\.items)
        #expect(items.first?.id == water)
        #expect(items.filter(\.isTicked).map(\.id) == [walk])
    }

    @Test func ticksAreSavedAndReadBackPerNight() throws {
        let suite = "RecoveryPlanModelTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let mine = MorningPlanDisplay.tickKey(eventId: "friday", item: "walk")
        let other = MorningPlanDisplay.tickKey(eventId: "saturday", item: "walk")

        var ticked = RecoveryPlanTicks.toggle(mine, in: [], defaults: defaults)
        _ = RecoveryPlanTicks.toggle(other, in: [], defaults: defaults)
        #expect(ticked == [mine])
        #expect(RecoveryPlanTicks.load(eventId: "friday", from: defaults) == [mine])

        ticked = RecoveryPlanTicks.toggle(mine, in: ticked, defaults: defaults)
        #expect(ticked.isEmpty)
        #expect(RecoveryPlanTicks.load(eventId: "friday", from: defaults).isEmpty)
    }
}
