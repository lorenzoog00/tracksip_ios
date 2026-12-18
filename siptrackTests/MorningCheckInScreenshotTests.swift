import SwiftUI
import Testing
@testable import siptrack

/// Draws the morning check-in in each of its states, at the default text size and at AX3,
/// into `morning-check-in/after/` of the `screenshots` artifact, beside `before/`.
@Suite(.serialized)
@MainActor
struct MorningCheckInScreenshotTests {
    @Test func rendersEveryState() async throws {
        try await ScreenshotRig.shoot([
            ("ready", AnyView(MorningCheckInContent(model: .sample(), selected: [.headache]))),
            ("building", AnyView(MorningCheckInContent(model: .sample(.building), selected: [.headache]))),
            ("failed", AnyView(MorningCheckInContent(model: .sample(.failed), selected: [.headache, .nausea]))),
            ("unavailable", AnyView(MorningCheckInContent(model: .sample(.unavailable)))),
            ("ai-off", AnyView(MorningCheckInContent(model: .sample(.aiOff)))),
        ], into: "morning-check-in/after", settle: .seconds(1))
    }

    @Test func buildingWinsThenAIOffThenUnavailableThenFailed() {
        typealias Content = MorningCheckInContent
        #expect(Content.status(building: true, aiEnabled: false, unavailable: true, failed: true) == .building)
        #expect(Content.status(building: false, aiEnabled: false, unavailable: true, failed: true) == .aiOff)
        #expect(Content.status(building: false, aiEnabled: true, unavailable: true, failed: true) == .unavailable)
        #expect(Content.status(building: false, aiEnabled: true, unavailable: false, failed: true) == .failed)
        #expect(Content.status(building: false, aiEnabled: true, unavailable: false, failed: false) == .ready)
    }
}
