import SwiftUI
import Testing
@testable import siptrack

/// Draws the Water sheet at the usual glass and at a bottle, at the default text size and at
/// AX3, into `water/` of the `screenshots` artifact; and checks the amounts it steps through.
@Suite(.serialized)
@MainActor
struct WaterScreenshotTests {
    private static func sheet(usual: Double) -> AnyView {
        AnyView(WaterSheet(usual: usual, onAdd: { _ in }, onCancel: {}))
    }

    @Test func rendersTheSheet() async throws {
        try await ScreenshotRig.shoot([
            ("glass", Self.sheet(usual: WaterAmount.glass)),
            ("bottle", Self.sheet(usual: 500)),
        ], into: "water")
    }

    @Test func stepsByFiftyWithinTheRange() {
        #expect(WaterAmount.stepped(250, by: 1) == 300)
        #expect(WaterAmount.stepped(250, by: -1) == 200)
        // An amount off the steps lands on the nearest one first.
        #expect(WaterAmount.stepped(333, by: 1) == 400)
        #expect(WaterAmount.stepped(WaterAmount.range.lowerBound, by: -1) == WaterAmount.range.lowerBound)
        #expect(WaterAmount.stepped(WaterAmount.range.upperBound, by: 1) == WaterAmount.range.upperBound)
    }

    @Test func opensWithinTheRange() {
        #expect(WaterAmount.clamped(0) == WaterAmount.range.lowerBound)
        #expect(WaterAmount.clamped(5_000) == WaterAmount.range.upperBound)
        #expect(WaterAmount.text(330) == "330 mL")
    }
}
