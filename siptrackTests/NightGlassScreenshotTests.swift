import SwiftUI
import Testing
@testable import siptrack

/// The pieces of the night screen under the glass: the three drinks, the actions, tonight's
/// log and the bar of the drink under way, at the default text size and at AX3, into
/// `build/screenshots/night-glass/after/`. The glass itself is `NightHeroScreenshotTests`.
@Suite(.serialized)
@MainActor
struct NightGlassScreenshotTests {
    @Test func rendersThePiecesUnderTheGlass() async throws {
        let state = NightScreenFixture.appState()
        defer { NightScreenFixture.removeSaved() }
        let drinks = Array(DrinkType.presets.prefix(3))
        let entries = state.nightStore.entries
        func type(_ entry: DrinkEntry) -> DrinkType? { state.drinkCatalog.allDrinkTypes.first { $0.id == entry.drinkTypeId } }
        try await ScreenshotRig.shoot([
            ("dial", AnyView(NightDial(drinks: drinks, counts: [drinks[0].id: 2], onPick: { _, _ in })
                .environment(NightActions.inert).padding(.vertical))),
            ("actions", AnyView(NightActionRow(onAllDrinks: {}, onWater: {}, onFood: {}, onEnd: {}, guideTarget: nil)
                .padding(.vertical))),
            ("log", AnyView(VStack(spacing: DSSpacing.xs) {
                NightLogRow(item: .drink(entries[3]), drinkType: type(entries[3]), isLatestDrink: false)
                NightLogRow(item: .drink(entries[1]), drinkType: type(entries[1]), isLatestDrink: false)
                NightLogRow(item: .water(state.nightStore.waterEntries[0]), drinkType: nil, isLatestDrink: false)
                NightLogRow(item: .food(state.nightStore.foodEntries[0]), drinkType: nil, isLatestDrink: false)
            }.padding())),
            ("time-bar", AnyView(DrinkTimeBar(title: "Your beer",
                                             time: DrinkTime(startedAt: Date().addingTimeInterval(-9 * 60), minutes: 20),
                                             isOnScreen: false).padding(.vertical))),
        ], into: "night-glass/after", settle: .seconds(2))
    }

    @Test func movesTheBarOnInStepsTooSmallToSee() {
        #expect(DrinkTime(startedAt: .now, minutes: 20).step == .seconds(6))
        #expect(DrinkTime(startedAt: .now, minutes: 1).step == .seconds(1))
        #expect(DrinkTime(startedAt: .now, minutes: 600).step == .seconds(10))
    }
}
