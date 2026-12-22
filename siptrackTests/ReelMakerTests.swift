import Foundation
import Testing
@testable import siptrack

/// The video's flow behind `ReelScreen`: when the saved one is played, when it is made again,
/// and what a cancel or an unreadable photo leaves. Real renderer and encoder, made-up photos,
/// files in a `TestApp` folder.
@Suite(.serialized)
@MainActor
struct ReelMakerTests {
    private let app = TestApp()
    private let story = ReelFixtures.story(photos: 4)
    private let eventId = "reel-night"
    private let reads = Reads()

    /// A video is kept only for a night on the phone.
    init() {
        app.storage.saveEvents([story.review.event])
    }

    private var stories: NightStoryStore {
        let assets = story.moments.compactMap(\.asset)
        return NightStoryStore(storage: app.storage, photos: { _ in assets })
    }

    private func maker(unreadable: Set<String> = [], cancel: Bool = false) -> ReelMaker {
        ReelMaker(stories: stories, load: { [reads] id in
            reads.ids.append(id)
            if cancel { withUnsafeCurrentTask { $0?.cancel() } }
            return unreadable.contains(id) ? nil : ReelFixtures.file(id)
        }, show: { _ in })
    }

    @Test func aMatchingKeyPlaysTheSavedVideoWithoutMakingItAgain() async throws {
        let first = await maker().make(eventId: eventId, review: story.review)
        guard case .ready(let made) = first else {
            Issue.record("No video was made: \(String(describing: first))")
            return
        }
        #expect(stories.state(of: eventId).videoKey != nil)
        reads.ids = []
        guard case .ready(let played) = await maker().make(eventId: eventId, review: story.review) else {
            Issue.record("The saved video was not played")
            return
        }
        #expect(played == made)
        #expect(reads.ids.isEmpty)
    }

    @Test func aNewCaptionMakesItAgain() async throws {
        _ = await maker().make(eventId: eventId, review: story.review)
        let key = stories.state(of: eventId).videoKey
        var state = stories.state(of: eventId)
        state.setCaption("Last round", for: try #require(story.bestPhoto).id)
        stories.save(state, of: eventId)
        reads.ids = []
        guard case .ready = await maker().make(eventId: eventId, review: story.review) else {
            Issue.record("No video was made")
            return
        }
        #expect(!reads.ids.isEmpty)
        #expect(stories.state(of: eventId).videoKey != key)
    }

    @Test func aCancelKeepsNothing() async {
        let maker = maker(cancel: true), review = story.review, eventId = eventId
        // Its own task, which the first photo's read cancels.
        let end = await Task { await maker.make(eventId: eventId, review: review) }.value
        if case .some(let state) = end { Issue.record("A cancel ended on \(state)") }
        #expect(stories.state(of: eventId).videoKey == nil)
        #expect(stories.savedVideo(of: eventId) == nil)
    }

    @Test func anUnreadablePhotoIsLeftOutAndEachPhotoIsReadOnce() async throws {
        let best = try #require(story.bestPhoto).id
        let lost = try #require(story.moments.compactMap(\.asset).first { $0.id != best }).id
        guard case .ready = await maker(unreadable: [lost]).make(eventId: eventId, review: story.review) else {
            Issue.record("No video was made")
            return
        }
        // The poster reads the best photo once more; every other photo is read once.
        let counted = Dictionary(reads.ids.map { ($0, 1) }, uniquingKeysWith: +)
        #expect(counted[lost] == 1)
        #expect(counted.filter { $0.key != best }.allSatisfy { $0.value == 1 })
    }

    @Test func noReadablePhotoFails() async {
        let ids = Set(story.moments.compactMap(\.asset).map(\.id))
        let end = await maker(unreadable: ids).make(eventId: eventId, review: story.review)
        guard case .failed(let message) = end else {
            Issue.record("Expected a failure, got \(String(describing: end))")
            return
        }
        #expect(message == ReelError.noPhotos.localizedDescription)
        #expect(stories.savedVideo(of: eventId) == nil)
    }

    @Test func aNightNoLongerOnThePhoneIsEmpty() async {
        guard case .empty = await maker().make(eventId: eventId, review: nil) else {
            Issue.record("Expected the empty state")
            return
        }
    }
}

/// The photos a maker read, in order.
@MainActor
private final class Reads {
    var ids: [String] = []
}
