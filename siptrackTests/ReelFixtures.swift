import Foundation
import UIKit
@testable import siptrack

/// A night with photos for the video's tests: drinks through the evening and made-up photos,
/// each a different colour with lights, so frames and crossfades can be told apart.
@MainActor
enum ReelFixtures {
    static let start = Date(timeIntervalSince1970: 1_795_000_000)
    static let hues: [CGFloat] = [0.92, 0.08, 0.55, 0.75, 0.13, 0.45, 0.62, 0.02, 0.33, 0.85]

    static func story(photos: Int = 6, name: String = "Rooftop") -> NightStory {
        let night = NightEvent(id: "reel-night", name: name, startTime: start,
                               endTime: start.addingTimeInterval(5 * 3600), drivingMode: false, createdAt: start)
        let entries = ["beer", "beer", "margarita", "tequila", "beer"].enumerated().map {
            DrinkEntry(id: "reel\($0.offset)", eventId: night.id, drinkTypeId: $0.element,
                       timestamp: start.addingTimeInterval(Double($0.offset) * 2400 + 600), quantity: 1,
                       comment: nil, volumeOverrideMl: nil, abvOverride: nil)
        }
        let review = NightReview(event: night, entries: entries, waters: [], foods: [], drinkTypes: DrinkType.presets,
                                 profile: UserProfile(), previousEvents: [])
        let assets = (0..<photos).map {
            StoryAsset(id: "shot-\($0)", timestamp: start.addingTimeInterval(Double($0) * 2400 + 1500), isVideo: false)
        }
        return NightStory(review: review, assets: assets, state: NightStoryState())
    }

    static let captions = ["shot-1": "First round", "shot-3": "Dancing on the roof"]

    /// A 1200×1600 photo: a dark gradient in its own colour with blurred lights.
    static func photo(_ id: String) -> UIImage {
        let index = Int(id.split(separator: "-").last.flatMap { Int($0) } ?? 0)
        let hue = hues[index % hues.count]
        let size = CGSize(width: 1200, height: 1600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [UIColor(hue: hue, saturation: 0.8, brightness: 0.85, alpha: 1).cgColor,
                          UIColor(hue: hue + 0.1, saturation: 0.9, brightness: 0.2, alpha: 1).cgColor]
            let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            for light in 0..<14 {
                let x = CGFloat((light * 379 + index * 211) % 1200), y = CGFloat((light * 613 + index * 97) % 1600)
                let radius = CGFloat(30 + (light * 37) % 90)
                UIColor(hue: hue + CGFloat(light) * 0.03, saturation: 0.4, brightness: 1, alpha: 0.35).setFill()
                context.cgContext.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
            }
        }
    }

    /// A photo's file, as `NightPhotoStore.exportData` reads it.
    static func file(_ id: String) -> Data? { photo(id).jpegData(compressionQuality: 0.9) }

    /// The plates drawn by the app's own renderer from these photos.
    static func made(_ story: NightStory) async throws -> (plan: ReelPlan, plates: [ReelPlan.Plate: Data]) {
        let made = try await ReelPlateRenderer.make(story: story, captions: captions, load: { file($0) }, progress: { _ in })
        guard let made else { throw ReelError.noPhotos }
        return made
    }

    static func temporaryVideo() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("reel-test-\(UUID().uuidString).mp4")
    }
}
