import UIKit

/// Keeps the app running after the screen locks until `end()`, so a call that is already
/// out (a post, a delete) comes back instead of being frozen with the app: a shot followed
/// by locking the phone still posts. If iOS runs out of time first, the hold just ends;
/// the queue sends the post again by the same photoId later. `ActivityStore` holds one
/// around its `seen_at` write when the app leaves the screen.
@MainActor
final class BackgroundHold {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // iOS calls this on the main thread.
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
