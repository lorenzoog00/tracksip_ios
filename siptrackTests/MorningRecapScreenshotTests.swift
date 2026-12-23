//
//  MorningRecapScreenshotTests.swift
//  siptrackTests
//

import AVFoundation
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws a night's recap, its first photo, a photo with its strip and label, and the night
/// in numbers with and without the check-in, into `build/screenshots/morning-recap/after/`;
/// and the pages of its video, into `morning-recap/video/`.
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
            return AnyView(MorningRecapContent(model: model, actions: .init(share: {}), start: start,
                                               loadPhoto: Self.photo))
        }
        try await ScreenshotRig.shoot([
            ("first", page(.photo(0))),
            ("photo", page(.photo(peak))),
            ("summary", page(.summary)),
            ("summary-done", page(.summary, checkIn: false)),
        ], into: "morning-recap/after") { view, text, scene in
            try await ScreenshotRig.draw(view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                                         height: ScreenshotRig.phoneHeight, in: scene, settle: .seconds(1))
        }
    }

    /// The video's plates, each as a page of the video shows it: a photo under its words, and
    /// the night in numbers.
    @Test func drawsTheVideoPages() async throws {
        let model = Self.model()
        let directory = try ScreenshotRig.outputDirectory("morning-recap/video")
        var image: UIImage?
        for await loaded in Self.photo("p1", ReelPlan.canvas) { image = loaded }
        let size = CGSize(width: 1080, height: 1920)
        func picture(_ plate: ReelPlan.Plate) throws -> UIImage {
            let data = try #require(RecapVideo.render(RecapVideoPlate(model: model, plate: plate, image: image),
                                                      opaque: plate.isOpaque))
            let picture = try #require(UIImage(data: data))
            #expect(picture.size.width * picture.scale == size.width)
            #expect(picture.size.height * picture.scale == size.height)
            return picture
        }
        let photo = try picture(.photo(1)), words = try picture(.words(1))
        let page = UIGraphicsImageRenderer(size: size, format: .init(for: .init(displayScale: 1))).image { _ in
            photo.draw(in: CGRect(origin: .zero, size: size))
            words.draw(in: CGRect(origin: .zero, size: size))
        }
        try ScreenshotRig.save(page, as: "photo.png", in: directory)
        try ScreenshotRig.save(try picture(.summary), as: "summary.png", in: directory)
    }

    /// Each photo is held for its time, then the numbers, in one 1080 × 1920 H.264 track.
    @Test func makesTheVideo() async throws {
        let model = Self.model()
        var progress = [Double]()
        let url = try await RecapVideo.make(model, loadPhoto: Self.photo) { progress.append($0) }
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let asset = AVURLAsset(url: url)
        let seconds = try await asset.load(.duration).seconds
        let plan = ReelPlan(photos: model.photos.count)
        #expect(abs(seconds - Double(plan.frameCount) / Double(ReelPlan.fps)) <= 1.0 / Double(ReelPlan.fps))
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 1080, height: 1920))
        let codec = try await track.load(.formatDescriptions).first.map(CMFormatDescriptionGetMediaSubType)
        #expect(codec == kCMVideoCodecType_H264)
        #expect(progress.max() == 1)
        #expect(url.lastPathComponent == "Tracksip \(model.title).mp4")
        RecapVideo.discard(url)
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }

    @Test func aTitleNeverBreaksTheFileName() {
        #expect(RecapVideo.fileName(title: "Friday Night") == "Tracksip Friday Night.mp4")
        #expect(RecapVideo.fileName(title: "Bday 1/2: Rooftop") == "Tracksip Bday 1 2  Rooftop.mp4")
        #expect(RecapVideo.fileName(title: "/:") == "Tracksip night.mp4")
    }

    /// A cancel in the middle of writing the frames leaves no file behind.
    @Test func aCancelLeavesNoVideo() async throws {
        let before = Self.videosInTemporaryFolder()
        let making = CancelBox()
        making.task = Task {
            try await RecapVideo.make(Self.model(), loadPhoto: Self.photo) { done in
                if done > 0.3 { making.task?.cancel() }
            }
        }
        let task = try #require(making.task)
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(Self.videosInTemporaryFolder() == before)
    }

    /// A photo that can't be read is left out, and a long night is cut to a dozen photos.
    @Test func theVideoKeepsAtMostADozenReadablePhotos() {
        let many = Array(0..<40)
        let picked = RecapVideo.spread(many, upTo: RecapVideo.maxPhotos)
        #expect(picked.count == RecapVideo.maxPhotos)
        #expect(picked.first == 0)
        #expect(picked.last == 39)
        #expect(picked == picked.sorted())
        #expect(RecapVideo.spread([1, 2], upTo: RecapVideo.maxPhotos) == [1, 2])
    }

    @Test func aPhotoThatWontLoadIsLeftOut() async throws {
        let model = Self.model()
        let url = try await RecapVideo.make(model) { id, size in
            id == "p1" ? AsyncStream { $0.finish() } : Self.photo(id, size)
        }
        defer { RecapVideo.discard(url) }
        let seconds = try await AVURLAsset(url: url).load(.duration).seconds
        let plan = ReelPlan(photos: model.photos.count - 1)
        #expect(abs(seconds - Double(plan.frameCount) / Double(ReelPlan.fps)) <= 1.0 / Double(ReelPlan.fps))
    }

    /// Every .mp4 under the temporary folder, however deep.
    private static func videosInTemporaryFolder() -> Set<String> {
        let enumerator = FileManager.default.enumerator(atPath: NSTemporaryDirectory())
        return Set((enumerator?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".mp4") })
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

/// The task a test cancels from inside its own progress.
@MainActor
private final class CancelBox {
    var task: Task<URL, Error>?
}
