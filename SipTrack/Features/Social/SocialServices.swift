import SwiftUI
import UIKit

/// What the Social views need from outside themselves: the posts' photos and the haptics.
/// The Social tab hands down the real ones (`SocialServices.live`); a picture of a screen
/// hands down its own, or nothing, and the photos stay on their placeholder.
nonisolated struct SocialServices {
    /// A photo already at hand at this size (one this phone just posted, or one in memory):
    /// drawn at once, with no load.
    var cachedPhoto: @MainActor (FeedPhotoSource, CGSize) -> UIImage? = { _, _ in nil }
    /// The photo decoded to fill `pixels`.
    var loadPhoto: @Sendable (FeedPhotoSource, CGSize) async throws -> UIImage = { _, _ in
        throw CancellationError()
    }
    /// A post's tiny preview, decoded and blurred, for the photo posted at the URL.
    var preview: @MainActor (Data, URL) -> UIImage? = { _, _ in nil }
    /// Starts loading these posts' photos, at `pixels`, before their cards ask for them.
    var prefetch: @MainActor ([PhotoPost], CGSize) -> Void = { _, _ in }
    var haptic: @MainActor (HapticPattern) -> Void = { _ in }
}

private nonisolated struct SocialServicesKey: EnvironmentKey {
    static var defaultValue: SocialServices { SocialServices() }
}

extension EnvironmentValues {
    nonisolated var socialServices: SocialServices {
        get { self[SocialServicesKey.self] }
        set { self[SocialServicesKey.self] = newValue }
    }
}
