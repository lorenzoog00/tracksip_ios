import SwiftUI

/// People's photos as `DSAvatar` draws them, through the feed's loader (`FeedPhotoLoader`): each
/// is decoded once at the size drawn and kept in memory. Every upload gets a new URL
/// (functions/avatar.js), so a photo kept under one never goes stale.
nonisolated struct AvatarPhotos: Sendable {
    /// The photo already in memory, decoded to fill these pixels.
    var cached: @MainActor @Sendable (URL, CGSize) -> UIImage? = {
        FeedPhotoLoader.shared.cachedImage(for: $0, pixels: $1)
    }
    /// The photo from the disk or the server; nil when it can't be had.
    var load: @MainActor @Sendable (URL, CGSize) async -> UIImage? = {
        try? await FeedPhotoLoader.shared.image(for: $0, pixels: $1)
    }
}

private nonisolated struct AvatarPhotosKey: EnvironmentKey {
    static let defaultValue = AvatarPhotos()
}

extension EnvironmentValues {
    /// A test can put its own faces in place of the loader's.
    nonisolated var avatarPhotos: AvatarPhotos {
        get { self[AvatarPhotosKey.self] }
        set { self[AvatarPhotosKey.self] = newValue }
    }
}
