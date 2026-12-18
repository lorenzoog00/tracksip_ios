import SwiftUI
import Testing
@testable import siptrack

/// Draws the top of the night screen, the BAC in its stage's colour, at Buzzed, Impaired and
/// Danger, and a driving night with its limit, each at the default text size and at AX3, into
/// `night-hero/` of the `screenshots` artifact. The first CI run of a change to it is the
/// "before".
@Suite(.serialized)
@MainActor
struct NightHeroScreenshotTests {
    /// 1h 29m ago.
    private static var start: Date { Date().addingTimeInterval(-89 * 60) }

    private static func hero(_ bac: Double, pours: Int, limit: Double? = nil) -> AnyView {
        AnyView(
            NightRing(bac: bac, limit: limit, pours: pours, start: start, size: 230, isOnScreen: false)
                .padding(.vertical, DSSpacing.l)
        )
    }

    @Test func rendersTheHeroAtThreeStages() async throws {
        try await ScreenshotRig.shoot([
            ("buzzed", Self.hero(0.04, pours: 2)),
            ("impaired", Self.hero(0.11, pours: 5)),
            ("danger", Self.hero(0.36, pours: 14)),
            ("driving", Self.hero(0.03, pours: 1, limit: 0.05)),
        ], into: "night-hero")
    }
}
