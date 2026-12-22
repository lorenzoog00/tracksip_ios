//
//  MorningRecapScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws a night's recap, its cover, a photo with its strip and label, and the night in
/// numbers with and without the check-in, into `build/screenshots/morning-recap/after/`.
@Suite(.serialized)
@MainActor
struct MorningRecapScreenshotTests {
    @Test func rendersEveryPage() async throws {
        let model = Self.model()
        #expect(model.photos.count == 3)
        #expect(model.photos.compactMap(\.label).count >= 2)
        let peak = model.photos.firstIndex { $0.label == .peak } ?? 1
        func page(_ start: MorningRecapContent.Page, checkIn: Bool = true) -> AnyView {
            var model = model
            model.offersCheckIn = checkIn
            return AnyView(MorningRecapContent(model: model, start: start, loadPhoto: Self.photo))
        }
        try await ScreenshotRig.shoot([
            ("cover", page(.cover)),
            ("photo", page(.photo(peak))),
            ("summary", page(.summary)),
            ("summary-done", page(.summary, checkIn: false)),
        ], into: "morning-recap/after") { view, text, scene in
            try await ScreenshotRig.draw(view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                                         height: ScreenshotRig.phoneHeight, in: scene, settle: .seconds(1))
        }
    }

    /// A plain photo for every page: a warm wash, like a bar's light.
    static func photo(_ id: String, _ size: CGSize) -> AsyncStream<UIImage> {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 90, height: 195)).image { context in
            UIColor(red: 0.45, green: 0.28, blue: 0.22, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 90, height: 195))
        }
        return AsyncStream { $0.yield(image); $0.finish() }
    }

    static func model() -> MorningRecapContent.Model {
        let start = Date().addingTimeInterval(-30 * 3600)
        let night = NightEvent(id: "shot-recap", name: "Rooftop", startTime: start,
                               endTime: start.addingTimeInterval(5 * 3600), drivingMode: false, createdAt: start)
        let entries = ["beer", "beer", "margarita", "tequila", "beer"].enumerated().map {
            DrinkEntry(id: "recap\($0.offset)", eventId: night.id, drinkTypeId: $0.element,
                       timestamp: start.addingTimeInterval(Double($0.offset) * 2400 + 600), quantity: 1,
                       comment: nil, volumeOverrideMl: nil, abvOverride: nil)
        }
        let review = NightReview(event: night, entries: entries, waters: [], foods: [], drinkTypes: DrinkType.presets,
                                 profile: UserProfile(), previousEvents: [])
        let peak = review.peak?.date ?? start.addingTimeInterval(3 * 3600)
        let photos = [start.addingTimeInterval(900), peak, start.addingTimeInterval(4.5 * 3600)].enumerated().map {
            StoryAsset(id: "p\($0.offset)", timestamp: $0.element, isVideo: false)
        }
        return MorningRecapContent.Model(review: review, photos: photos, drinkTypes: DrinkType.presets,
                                         offersCheckIn: true)
    }
}
