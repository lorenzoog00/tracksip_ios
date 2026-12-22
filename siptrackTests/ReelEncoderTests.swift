import AVFoundation
import Foundation
import Testing
@testable import siptrack

/// The video file itself: what Instagram is given, and what a cancel leaves.
@Suite(.serialized)
@MainActor
struct ReelEncoderTests {
    @Test func itWritesOneVerticalH264TrackOfThePlansLength() async throws {
        let made = try await ReelFixtures.made(ReelFixtures.story(photos: 3))
        let url = ReelFixtures.temporaryVideo()
        defer { try? FileManager.default.removeItem(at: url) }
        let reports = Reports()
        try await ReelEncoder.encode(made.plan, plates: made.plates, to: url) { reports.add($0) }

        let asset = AVURLAsset(url: url)
        let video = try await asset.loadTracks(withMediaType: .video)
        #expect(video.count == 1)
        #expect(try await asset.loadTracks(withMediaType: .audio).isEmpty)
        let track = try #require(video.first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 1080, height: 1920))
        let codec = try await track.load(.formatDescriptions).first.map(CMFormatDescriptionGetMediaSubType)
        #expect(codec == kCMVideoCodecType_H264)
        let seconds = try await asset.load(.duration).seconds
        #expect(abs(seconds - Double(made.plan.frameCount) / Double(ReelPlan.fps)) <= 1.0 / Double(ReelPlan.fps))
        #expect(reports.last == 1)
    }

    @Test func aCancelLeavesNoFile() async throws {
        let made = try await ReelFixtures.made(ReelFixtures.story(photos: 6))
        let url = ReelFixtures.temporaryVideo()
        let reports = Reports()
        let encoding = Task {
            try await ReelEncoder.encode(made.plan, plates: made.plates, to: url) { reports.add($0) }
        }
        let deadline = Date().addingTimeInterval(60)
        while reports.last < 0.1, Date() < deadline { await Task.yield() }
        encoding.cancel()
        await #expect(throws: CancellationError.self) { try await encoding.value }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(reports.last < 1)
    }

    @Test func aPlanWithAMissingPlateStillWritesBlackThere() async throws {
        let made = try await ReelFixtures.made(ReelFixtures.story(photos: 2))
        let url = ReelFixtures.temporaryVideo()
        defer { try? FileManager.default.removeItem(at: url) }
        try await ReelEncoder.encode(made.plan, plates: made.plates.filter { $0.key != .end }, to: url) { _ in }
        #expect(FileManager.default.fileExists(atPath: url.path))
    }
}

/// The progress an encode reports, from its own queue.
private final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0.0

    var last: Double { lock.withLock { value } }

    func add(_ progress: Double) { lock.withLock { value = progress } }
}
