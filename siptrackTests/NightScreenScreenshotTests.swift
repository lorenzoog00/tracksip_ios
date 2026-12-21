import SwiftUI
import Testing
@testable import siptrack

/// The night screen on a live night: driving and past the limit, at its ceiling, and with
/// a drink's Undo toast; and "Heads up" before a drink. At the default text size and at
/// AX3, into `build/screenshots/night-screen/after/`.
@Suite(.serialized)
@MainActor
struct NightScreenScreenshotTests {
    @Test func rendersTheNightScreen() async throws {
        let scene = try await ScreenshotRig.windowScene()
        let directory = try ScreenshotRig.outputDirectory("night-screen/after")
        defer { NightScreenFixture.removeSaved() }
        let cases: [(String, AppLifecycle)] = [
            ("driving", NightScreenFixture.appState()),
            ("ceiling", NightScreenFixture.appState(driving: false)),
            ("toast", {
                let state = NightScreenFixture.appState(driving: false, ceiling: nil)
                state.nightStore.drinkUndo.entry = state.nightStore.entries[3]
                return state
            }()),
        ]
        for (name, state) in cases {
            for size in ScreenshotRig.sizes {
                let screen = NavigationStack { NightScreen(eventId: NightScreenFixture.liveId) }
                    .environment(state.nightStore)
                    .environment(state.liveNight)
                    .environment(state.drinkCatalog)
                    .environment(state.profileStore)
                    .environment(NightActions.inert)
                    .environment(Router())
                    .frame(width: ScreenshotRig.width, height: ScreenshotRig.phoneHeight)
                    .environment(\.dynamicTypeSize, size.text)
                    .preferredColorScheme(.dark)
                let image = try await ScreenshotRig.draw(screen, height: ScreenshotRig.phoneHeight, in: scene,
                                                         settle: .seconds(2))
                try ScreenshotRig.save(image, as: "\(name)-\(size.name).png", in: directory)
            }
        }
    }

    @Test func rendersHeadsUp() async throws {
        let state = NightScreenFixture.appState()
        defer { NightScreenFixture.removeSaved() }
        let tequila = try #require(DrinkType.presets.first { $0.id == "tequila" })
        let warning = try #require(state.nightStore.drinkWarning(for: tequila, size: nil, event: state.nightStore.events[0]))
        let scene = try await ScreenshotRig.windowScene()
        let directory = try ScreenshotRig.outputDirectory("night-screen/after")
        for size in ScreenshotRig.sizes {
            let sheet = OverLimitWarningSheet(warning: warning, onDrinkAnyway: {}, onAddWater: {}, onAddSnack: {},
                                              onWait: {}, onCancel: {})
                .frame(width: ScreenshotRig.width, height: ScreenshotRig.phoneHeight)
                .environment(\.dynamicTypeSize, size.text)
                .preferredColorScheme(.dark)
            let image = try await ScreenshotRig.draw(sheet, height: ScreenshotRig.phoneHeight, in: scene)
            try ScreenshotRig.save(image, as: "warning-\(size.name).png", in: directory)
        }
    }
}
