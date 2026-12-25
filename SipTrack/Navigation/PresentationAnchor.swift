import UIKit

/// Finding the controller to present something from. `connectedScenes` is a set, so its first
/// element may be a background scene; the first window may be an alert's or the keyboard's; and
/// UIKit quietly refuses to present on a controller that is already presenting. So: the key
/// window of the scene in front, and `waitingForDismissal()` for something presented **now**,
/// `root()` for a reference that has to stay valid **later**.
@MainActor
enum PresentationAnchor {

    /// The stable bottom of the stack.
    ///
    /// Use when the controller is **stored** rather than presented on: whatever
    /// happened to be on top when it was read may be a sheet that is long gone.
    static func root() -> UIViewController? {
        rootOfKeyWindow()
    }

    /// The controller on top, once anything in the middle of being dismissed
    /// has gone: the case where a button inside a sheet or dialog opens
    /// another one, and the old one has not finished leaving yet.
    static func waitingForDismissal(
        timeout: Duration = .seconds(2)
    ) async throws -> UIViewController {
        guard let root = rootOfKeyWindow() else {
            throw NSError(
                domain: "PresentationAnchor", code: 400,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "Could not open the next screen. Please try again.")]
            )
        }
        let step = Duration.milliseconds(50)
        var waited = Duration.zero
        while waited < timeout {
            let top = topMost(from: root)
            if top.presentedViewController == nil { return top }
            try? await Task.sleep(for: step)
            waited += step
        }
        // Waited long enough. Hand back what is on top and let UIKit report
        // what it thinks rather than blocking here any longer.
        return topMost(from: root)
    }

    // MARK: -

    private static func rootOfKeyWindow() -> UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .windows.first { $0.isKeyWindow }?
            .rootViewController
    }

    /// Stops at anything being dismissed, so a caller that can wait knows to
    /// wait rather than targeting a controller that is about to disappear.
    private static func topMost(from root: UIViewController) -> UIViewController {
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}
