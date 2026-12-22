import Foundation
import Observation

/// Where a night's story is kept on the phone: `DataStore` in the app.
protocol NightStoryStorage: AnyObject {
    func loadNightStoryState(eventId: String) -> NightStoryState
    func saveNightStoryState(_ state: NightStoryState, eventId: String)
    func savedNightStoryVideo(eventId: String) -> URL?
    func saveNightStoryVideo(from source: URL, eventId: String) throws -> URL
}

extension DataStore: NightStoryStorage {}

/// A night's story: its captions, the photos left out, the video made of it, and the story
/// row the Summary shows. Read by the Summary and `StoryScreen`.
@MainActor
@Observable
final class NightStoryStore {
    @ObservationIgnored private let storage: any NightStoryStorage
    /// The night's photos taken on this phone (`NightPhotoStore` in the app).
    @ObservationIgnored private let photos: (String) -> [StoryAsset]
    /// Deletes a photo from the phone and, if it was posted, the post (`PhotoPostCenter`).
    @ObservationIgnored let deletePhoto: (String) async -> Void

    init(storage: any NightStoryStorage, photos: @escaping (String) -> [StoryAsset],
         deletePhoto: @escaping (String) async -> Void = { _ in }) {
        self.storage = storage
        self.photos = photos
        self.deletePhoto = deletePhoto
    }

    func state(of eventId: String) -> NightStoryState { storage.loadNightStoryState(eventId: eventId) }
    func save(_ state: NightStoryState, of eventId: String) { storage.saveNightStoryState(state, eventId: eventId) }
    func savedVideo(of eventId: String) -> URL? { storage.savedNightStoryVideo(eventId: eventId) }
    func saveVideo(from source: URL, of eventId: String) throws -> URL {
        try storage.saveNightStoryVideo(from: source, eventId: eventId)
    }
    func assets(of eventId: String) -> [StoryAsset] { photos(eventId) }
    /// The night's story as saved: its photos on this phone, less the ones left out.
    func story(of review: NightReview) -> NightStory {
        NightStory(review: review, assets: assets(of: review.event.id), state: state(of: review.event.id))
    }
    /// Whether the night makes a video: its story has a best photo (`ReelPlan`). Asked before
    /// its morning notification is set.
    func makesVideo(_ review: NightReview) -> Bool { story(of: review).bestPhoto != nil }

    /// The story's row of the Summary, and whether the night has photos at all: the photos
    /// left in, three of them to preview (the start, the middle and the end), and whether
    /// it was made before or saved as a video.
    func summaryRow(of eventId: String) -> (story: SummarySnapshot.Story, hasMedia: Bool) {
        let state = state(of: eventId)
        let assets = assets(of: eventId)
        let selected = assets.filter { !state.excludedAssetIds.contains($0.id) }
        let previews = selected.count > 3
            ? [selected[0], selected[selected.count / 2], selected[selected.count - 1]]
            : selected
        let story = SummarySnapshot.Story(photoCount: selected.count, created: state.generatedAt != nil,
                                          previews: previews, hasSavedVideo: savedVideo(of: eventId) != nil)
        return (story, !assets.isEmpty)
    }
}
