import AVFoundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Makes a night's video from made-up photos with the app's own renderer and encoder, then
/// saves frames of it, a contact sheet and the video itself into `reel/`, and draws the video
/// screen in each state into `reel/after/`.
@Suite(.serialized)
@MainActor
struct ReelScreenshotTests {
    @Test func rendersTheVideosFrames() async throws {
        let made = try await ReelFixtures.made(ReelFixtures.story(photos: 6))
        let plan = made.plan
        let directory = try ScreenshotRig.outputDirectory("reel")
        let url = directory.appendingPathComponent("reel.mp4")
        try await ReelEncoder.encode(plan, plates: made.plates, to: url) { _ in }

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        func still(_ frame: Int) async throws -> UIImage {
            let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(ReelPlan.fps))
            return UIImage(cgImage: try await generator.image(at: time).image)
        }
        let photo = try #require(plan.beats.first { $0.kind == .photo && !$0.punch } ?? plan.beats.first { $0.kind == .photo })
        let cut = plan.beats[2]
        let figure = try #require(plan.beats.first { $0.kind == .figure })
        let end = try #require(plan.beats.last)
        let frames = [("hook-0", 0), ("hook-12", 12), ("photo", photo.startFrame + photo.frames / 2),
                      ("crossfade", cut.startFrame + ReelPlan.cutFrames / 2), ("figure", figure.startFrame + 30),
                      ("end", end.startFrame + 40)]
        for (name, frame) in frames {
            let image = try await still(frame)
            #expect(image.size == CGSize(width: 1080, height: 1920))
            try ScreenshotRig.save(image, as: "\(name).png", in: directory)
        }
        let sheet = try await (0..<15).asyncMap { try await still($0 * (plan.frameCount - 1) / 14) }
        try ScreenshotRig.save(Self.contactSheet(sheet), as: "contact-sheet.png", in: directory)
    }

    @Test func rendersEveryState() async throws {
        let poster = ReelFixtures.photo("shot-3")
        // Its own video: run alone, the ready state still plays one.
        let made = try await ReelFixtures.made(ReelFixtures.story(photos: 2))
        let video = ReelFixtures.temporaryVideo()
        defer { try? FileManager.default.removeItem(at: video) }
        try await ReelEncoder.encode(made.plan, plates: made.plates, to: video) { _ in }
        #expect(FileManager.default.fileExists(atPath: video.path))
        try await ScreenshotRig.shoot([
            ("making", AnyView(ReelContent(state: .making(poster: poster, progress: 0.42)))),
            ("ready", AnyView(ReelContent(state: .ready(video)))),
            ("failed", AnyView(ReelContent(state: .failed(ReelError.encoding.localizedDescription)))),
            ("empty", AnyView(ReelContent(state: .empty("No photos from this night on this phone.")))),
        ], into: "reel/after") { view, text, scene in
            try await ScreenshotRig.draw(view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                                         height: ScreenshotRig.phoneHeight, in: scene, settle: .seconds(1))
        }
    }

    /// Five frames a row, each a fifth of its size.
    private static func contactSheet(_ frames: [UIImage]) -> UIImage {
        let cell = CGSize(width: 216, height: 384), gap: CGFloat = 8, columns = 5
        let rows = (frames.count + columns - 1) / columns
        let size = CGSize(width: CGFloat(columns) * (cell.width + gap) + gap, height: CGFloat(rows) * (cell.height + gap) + gap)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (index, frame) in frames.enumerated() {
                let origin = CGPoint(x: gap + CGFloat(index % columns) * (cell.width + gap),
                                     y: gap + CGFloat(index / columns) * (cell.height + gap))
                frame.draw(in: CGRect(origin: origin, size: cell))
            }
        }
    }
}

private extension Sequence {
    func asyncMap<T>(_ transform: (Element) async throws -> T) async rethrows -> [T] {
        var mapped: [T] = []
        for element in self { try await mapped.append(transform(element)) }
        return mapped
    }
}
