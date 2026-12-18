import SwiftUI
import Testing
@testable import siptrack

/// Draws the top of the night screen, the BAC in its stage's colour, at Buzzed, Impaired and
/// Danger, and a driving night with its limit, each at the default text size and at AX3, into
/// `build/screenshots/night-hero/`, which is `night-hero/` of the `screenshots` artifact. CI
/// runs the files that name that folder.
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

    /// The same ring at the size of Social's photo stamp, over a mid-grey "photo".
    @Test func rendersTheStampRing() async throws {
        func stamp(_ bac: Double) -> AnyView {
            AnyView(
                BACRing(bac: bac, size: .stamp)
                    .padding(DSSpacing.l)
                    .background(DSColor.surfaceRaised)
            )
        }
        try await ScreenshotRig.shoot([
            ("stamp-buzzed", stamp(0.04)),
            ("stamp-impaired", stamp(0.11)),
            ("stamp-danger", stamp(0.36)),
        ], into: "night-hero")
    }
}
