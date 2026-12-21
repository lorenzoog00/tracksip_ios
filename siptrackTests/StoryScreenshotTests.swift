//
//  StoryScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws a night's story, its first, peak and end cards (no photos, so the stage backdrop),
/// into `build/screenshots/story/before/`.
@Suite(.serialized)
@MainActor
struct StoryScreenshotTests {
    @Test func rendersTheOldCards() async throws {
        let review = Self.review()
        let story = NightStory(review: review, assets: [], state: NightStoryState())
        let pages: [ScreenshotRig.Page] = ["start", "peak", "end"].compactMap { id in
            guard let moment = story.moments.first(where: { $0.id == id }) else { return nil }
            return (id, AnyView(StoryCardView(story: story, moment: moment, image: nil,
                                              caption: id == "peak" ? "Dancing on the roof" : nil)))
        }
        #expect(pages.count == 3)
        try await ScreenshotRig.shoot(pages, into: "story/before") { view, text, scene in
            try await ScreenshotRig.draw(view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                                         height: ScreenshotRig.phoneHeight, in: scene, settle: .seconds(1))
        }
    }

    static func review() -> NightReview {
        let start = Date().addingTimeInterval(-30 * 3600)
        let night = NightEvent(id: "shot-story", name: "Rooftop", startTime: start,
                               endTime: start.addingTimeInterval(5 * 3600), drivingMode: false, createdAt: start)
        let entries = ["beer", "beer", "margarita", "tequila", "beer"].enumerated().map {
            DrinkEntry(id: "story\($0.offset)", eventId: night.id, drinkTypeId: $0.element,
                       timestamp: start.addingTimeInterval(Double($0.offset) * 2400 + 600), quantity: 1,
                       comment: nil, volumeOverrideMl: nil, abvOverride: nil)
        }
        return NightReview(event: night, entries: entries, waters: [], foods: [], drinkTypes: DrinkType.presets,
                           profile: UserProfile(), previousEvents: [])
    }
}
