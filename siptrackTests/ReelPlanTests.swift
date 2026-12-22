import Foundation
import Testing
@testable import siptrack

/// The night's video as numbers: which photos, how long, and what each frame shows.
@MainActor
struct ReelPlanTests {
    private let origin = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func aNightWithoutPhotosHasNoVideo() {
        #expect(ReelPlan(story: story(photos: 0, drinks: 3), captions: [:]) == nil)
        #expect(ReelPlan(story: story(photos: 0, drinks: 0, clips: 2), captions: [:]) == nil)
    }

    @Test func theBeatsFollowOneAnotherAndFrameZeroIsAPhoto() throws {
        let plan = try #require(ReelPlan(story: story(photos: 6, drinks: 4), captions: [:]))
        #expect(plan.beats.map(\.kind) == [.hook] + Array(repeating: .photo, count: 6) + [.peak, .end])
        #expect(plan.beats[0].frames == 36)
        #expect(plan.beats.last?.frames == 78)
        var start = 0
        for beat in plan.beats {
            #expect(beat.startFrame == start)
            #expect(beat.frames >= 27)
            start += beat.frames
        }
        #expect(plan.frameCount == start)
        let first = try #require(plan.layers(atFrame: 0).first)
        #expect(first.plate == .photo(plan.beats[0].assetId))
        #expect(first.opacity == 1)
        #expect(abs(first.scale - ReelPlan.slam) < 0.01)
        #expect(plan.layers(atFrame: plan.frameCount).isEmpty)
    }

    @Test func atMostEightPhotosAndTheBestOneLeads() throws {
        let story = story(photos: 30, drinks: 6)
        let plan = try #require(ReelPlan(story: story, captions: [:]))
        let photos = plan.beats.filter { $0.kind == .photo }.map(\.assetId)
        #expect(photos.count == ReelPlan.maxPhotos)
        #expect(photos.contains(try #require(story.bestPhoto).id))
        #expect(plan.beats[0].assetId == story.bestPhoto?.id)
    }

    @Test func withTwoPhotosTheHooksPhotoIsNotShownAgain() throws {
        let plan = try #require(ReelPlan(story: story(photos: 2, drinks: 2), captions: [:]))
        let photos = plan.beats.filter { $0.kind == .photo }.map(\.assetId)
        #expect(photos.count == 1)
        #expect(!photos.contains(plan.beats[0].assetId))
    }

    @Test func oneSoberPhotoIsAHookAndAnEnd() throws {
        let plan = try #require(ReelPlan(story: story(photos: 1, drinks: 0), captions: [:]))
        #expect(plan.beats.map(\.kind) == [.hook, .end])
        #expect(plan.beats[0].frames == 72)
        #expect(plan.figure == 0)
    }

    @Test func aCutCrossfadesTwoPhotosThatAddUpToOne() throws {
        let plan = try #require(ReelPlan(story: story(photos: 5, drinks: 3), captions: [:]))
        let second = plan.beats[1]
        for frame in second.startFrame..<(second.startFrame + ReelPlan.cutFrames) {
            let photos = plan.layers(atFrame: frame).filter(\.plate.isOpaque)
            #expect(abs(photos.map(\.opacity).reduce(0, +) - 1) < 0.0001)
        }
        let settled = plan.layers(atFrame: second.startFrame + ReelPlan.cutFrames).filter(\.plate.isOpaque)
        #expect(settled.map(\.plate) == [.photo(second.assetId)])
    }

    @Test func thePeakCutsThroughBlackAndCountsUpToTheMean() throws {
        let story = story(photos: 4, drinks: 5)
        let plan = try #require(ReelPlan(story: story, captions: [:]))
        let peak = try #require(plan.beats.first { $0.kind == .peak })
        #expect(plan.layers(atFrame: peak.startFrame).isEmpty)
        #expect(plan.layers(atFrame: peak.startFrame + 1).isEmpty)
        let counted = plan.layers(atFrame: peak.startFrame + 30).map(\.plate)
        #expect(counted == [.peakBackdrop, .peakNumber(ReelPlan.numberSteps - 1)])
        let top = try #require(story.review.peak).bac
        #expect(plan.figure > 0)
        #expect(plan.figure < top)
    }

    @Test func theCurveRunsUnderTheHookAndThePhotosOnly() throws {
        let plan = try #require(ReelPlan(story: story(photos: 4, drinks: 3), captions: [:]))
        let peak = try #require(plan.beats.first { $0.kind == .peak })
        #expect(plan.spineTrack.count == peak.startFrame)
        #expect(plan.layers(atFrame: 0).contains { $0.plate == .spine })
        #expect(!plan.layers(atFrame: peak.startFrame + 10).contains { $0.plate == .spine })
        let reveals = (0..<peak.startFrame).compactMap { frame in plan.layers(atFrame: frame).first { $0.plate == .spine }?.reveal }
        #expect(reveals == reveals.sorted())
        #expect(abs((reveals.last ?? 0) - 1) < 0.02)
        #expect(plan.plates.contains(.dot))
    }

    @Test func theFingerprintChangesWithWhatTheVideoShows() throws {
        let story = story(photos: 3, drinks: 2)
        let plain = try #require(ReelPlan(story: story, captions: [:]))
        #expect(try #require(ReelPlan(story: story, captions: [:])).fingerprint == plain.fingerprint)
        let id = plain.beats[1].assetId
        #expect(try #require(ReelPlan(story: story, captions: [id: "Best round"])).fingerprint != plain.fingerprint)
        #expect(try #require(ReelPlan(story: self.story(photos: 4, drinks: 2), captions: [:])).fingerprint != plain.fingerprint)
    }

    /// A two-hour night: `photos` every twenty minutes, `drinks` every fifteen from its start.
    private func story(photos: Int, drinks: Int, clips: Int = 0) -> NightStory {
        let event = NightEvent(id: "night", userId: "person", name: "Friday", startTime: origin,
                               endTime: origin.addingTimeInterval(4 * 3600), drivingMode: false, bacLimit: nil,
                               notes: nil, createdAt: origin)
        let entries = (0..<drinks).map {
            DrinkEntry(id: "drink-\($0)", eventId: event.id, drinkTypeId: "beer", timestamp: origin.addingTimeInterval(Double($0) * 900),
                       quantity: 1, comment: nil, volumeOverrideMl: nil, abvOverride: nil)
        }
        let assets = (0..<photos).map {
            StoryAsset(id: "photo-\($0)", timestamp: origin.addingTimeInterval(Double($0 + 1) * 1200 / Double(max(1, photos / 6))),
                       isVideo: false)
        } + (0..<clips).map { StoryAsset(id: "clip-\($0)", timestamp: origin.addingTimeInterval(Double($0 + 1) * 600), isVideo: true) }
        let review = NightReview(event: event, entries: entries, waters: [], foods: [], drinkTypes: DrinkType.presets,
                                 profile: UserProfile(), previousEvents: [])
        return NightStory(review: review, assets: assets, state: NightStoryState())
    }
}
