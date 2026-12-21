import Foundation

/// The pause between two photos of a night card's reel, here rather than in the view, so the
/// card owns no clock.
nonisolated enum NightPhotoReelWait {
    static let interval: Duration = .seconds(3)

    /// Returns after `interval`, or at once when the task is cancelled.
    static func next() async {
        try? await Task.sleep(for: interval)
    }
}
