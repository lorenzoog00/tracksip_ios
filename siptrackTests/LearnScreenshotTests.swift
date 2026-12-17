import SwiftUI
import Testing
@testable import siptrack

/// Draws the Alcohol & BAC guide as it is before its rebuild into `learn/before/` of the
/// `screenshots` artifact. The old view scrolls itself, so it is drawn one screen tall.
@Suite(.serialized)
@MainActor
struct LearnScreenshotTests {
    @Test func rendersEveryState() async throws {
        try await ScreenshotRig.shoot([("typical", AnyView(LearnView()))], into: "learn/before") { view, text, scene in
            try await ScreenshotRig.draw(
                view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                height: ScreenshotRig.phoneHeight, in: scene)
        }
    }
}
