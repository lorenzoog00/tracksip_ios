import SwiftUI
import Testing
@testable import siptrack

/// Draws the Alcohol & BAC guide, each page at the default text size and at AX3, into
/// `learn/after/` of the `screenshots` artifact, beside `learn/before/` of its first CI run.
@Suite(.serialized)
@MainActor
struct LearnScreenshotTests {
    @Test func rendersEveryState() async throws {
        let guide = LearnContent.Model.guide
        try await ScreenshotRig.shoot([
            ("typical", AnyView(LearnContent(model: guide))),
            ("open", AnyView(LearnContent(model: guide, open: [guide.topics[1].id]))),
        ], into: "learn/after")
    }

    @Test func listsEveryStageAndTopic() {
        let guide = LearnContent.Model.guide
        #expect(guide.stages.count == IntoxicationStage.all.count)
        #expect(guide.stages[3].range == "0.08–0.15%")
        #expect(Set(guide.topics.map(\.id)).count == guide.topics.count)
        #expect(guide.topics.allSatisfy { !$0.sources.isEmpty })
    }
}
