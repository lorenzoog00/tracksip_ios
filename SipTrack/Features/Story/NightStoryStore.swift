import Foundation
import UIKit
import Observation

/// Where a night's story is kept on the phone: `DataStore` in the app.
protocol NightStoryStorage: AnyObject {
    func loadNightStoryState(eventId: String) -> NightStoryState
}

extension DataStore: NightStoryStorage {}

/// A night's photos for its recap, without the ones left out, and the recap's row on the
/// Summary. Read by the Summary and `MorningRecapScreen`.
@MainActor
@Observable
final class NightStoryStore {
    @ObservationIgnored private let storage: any NightStoryStorage
    /// The night's photos taken on this phone (`NightPhotoStore` in the app).
    @ObservationIgnored private let photos: (String) -> [StoryAsset]
    /// A shot's two photos apart (`NightPhotoParts` in the app).
    @ObservationIgnored private let parts: (String) async -> (main: UIImage, inset: UIImage)?

    init(storage: any NightStoryStorage, photos: @escaping (String) -> [StoryAsset],
         parts: @escaping (String) async -> (main: UIImage, inset: UIImage)? = { _ in nil }) {
        self.storage = storage
        self.photos = photos
        self.parts = parts
    }

    /// The big and small photos of the shot `assetId`, for the video's editor; nil when this
    /// phone only has them as one.
    func parts(of assetId: String) async -> (main: UIImage, inset: UIImage)? {
        await parts(assetId)
    }

    /// The night's photos, without the ones taken out of its story before.
    func recapPhotos(of eventId: String) -> [StoryAsset] {
        let excluded = storage.loadNightStoryState(eventId: eventId).excludedAssetIds
        return photos(eventId).filter { !excluded.contains($0.id) }
    }

    /// The recap's row of the Summary: its photos, and three of them to preview (the start,
    /// the middle and the end).
    func summaryRow(of eventId: String) -> SummarySnapshot.Story {
        let selected = recapPhotos(of: eventId)
        let previews = selected.count > 3
            ? [selected[0], selected[selected.count / 2], selected[selected.count - 1]]
            : selected
        return SummarySnapshot.Story(photoCount: selected.count, previews: previews)
    }
}
