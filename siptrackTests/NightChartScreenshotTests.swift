import SwiftUI
import Testing
@testable import siptrack

/// The night's chart card (`NightBACChartCard`), on a night still going and on one that
/// ended, at the default text size and at AX3, into `build/screenshots/night-chart/after/`.
@Suite(.serialized)
@MainActor
struct NightChartScreenshotTests {
    @Test func rendersALiveAndAFinishedNight() async throws {
        try await ScreenshotRig.shoot([
            ("live", AnyView(NightBACChartCard(data: NightScreenFixture.chart()).padding(DSSpacing.m))),
            ("finished", AnyView(NightBACChartCard(data: NightScreenFixture.chart(finished: true))
                .padding(DSSpacing.m))),
        ], into: "night-chart/after")
    }
}
