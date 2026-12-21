import SwiftUI
import Testing
@testable import siptrack

/// The drink picker ("All drinks"): its content on a night with drinks, and the drawer from
/// the stores under its bar, at the default text size and at AX3, into
/// `build/screenshots/night-picker/after/`. Also what its search and filters let through.
@Suite(.serialized)
@MainActor
struct DrinkPickerScreenshotTests {
    @Test func rendersThePickerAndTheDrawer() async throws {
        let state = NightScreenFixture.appState()
        defer { NightScreenFixture.removeSaved() }
        let drinks = state.drinkCatalog.allDrinkTypes
        let model = DrinkPickerContent.Model(
            drinks: drinks, quickPicks: state.liveNight.quickPicks(for: NightScreenFixture.liveId, among: drinks),
            favorites: [], lastLogged: Dictionary(state.nightStore.entries.map { ($0.drinkTypeId, $0.timestamp) },
                                                  uniquingKeysWith: max)
        )
        let actions = DrinkPickerContent.Actions(pick: { _, _ in }, pickOther: { _ in }, createDrink: {}, manage: {})
        try await ScreenshotRig.shoot([
            ("picker", AnyView(DrinkPickerContent(model: model, query: .constant(DrinkPickerQuery()), actions: actions))),
            ("no-match", AnyView(DrinkPickerContent(model: model, query: .constant(DrinkPickerQuery(text: "zzz")),
                                                    actions: actions))),
        ], into: "night-picker/after")
        let scene = try await ScreenshotRig.windowScene()
        let directory = try ScreenshotRig.outputDirectory("night-picker/after")
        for size in ScreenshotRig.sizes {
            let drawer = DrinkPickerScreen(eventId: NightScreenFixture.liveId, onPick: { _, _ in }, onManage: {})
                .environment(state.nightStore)
                .environment(state.liveNight)
                .environment(state.drinkCatalog)
                .environment(state.profileStore)
                .environment(NightActions.inert)
                .frame(width: ScreenshotRig.width, height: ScreenshotRig.phoneHeight)
                .environment(\.dynamicTypeSize, size.text)
                .preferredColorScheme(.dark)
            let image = try await ScreenshotRig.draw(drawer, height: ScreenshotRig.phoneHeight, in: scene)
            try ScreenshotRig.save(image, as: "drawer-\(size.name).png", in: directory)
        }
    }

    @Test func findsEveryWordTypedInAnyOrder() {
        let names = DrinkPickerQuery(text: " tonic  gin ").drinks(DrinkType.presets, favorites: []).map(\.name)
        #expect(names.contains("Gin & Tonic"))
        #expect(DrinkPickerQuery(text: "jager").drinks(
            [DrinkType(id: "j", name: "Jägermeister", defaultVolumeMl: 30, defaultAbv: 35, caloriesPerServing: 0,
                       isPreset: false, icon: "cup", colorHex: nil)], favorites: []).count == 1)
    }

    @Test func showsTheQuickPicksOnlyOnAllWithNothingTyped() {
        #expect(DrinkPickerQuery().showsQuickPicks)
        #expect(!DrinkPickerQuery(text: "beer").showsQuickPicks)
        #expect(!DrinkPickerQuery(filter: .wine).showsQuickPicks)
        let favorites = DrinkPickerQuery(filter: .favorites).drinks(DrinkType.presets, favorites: ["beer"])
        #expect(favorites.map(\.id) == ["beer"])
    }

    @Test func takesACustomVolumeOfOneToTwoThousandMilliliters() {
        #expect(NightActions.customVolume(from: " 330,5 ") == 330.5)
        #expect(NightActions.customVolume(from: "0") == nil)
        #expect(NightActions.customVolume(from: "2001") == nil)
        #expect(NightActions.customVolume(from: "abc") == nil)
    }
}
