import Foundation

/// When a screen's claim, on where toasts sit or on hiding the tab bar, goes after the screen
/// has left. A full-screen cover going over a screen counts as leaving it, and the night
/// camera's cover closes back onto the night screen. So a night camera on screen holds the
/// claim, and it goes `grace` after its screen left or a camera was last seen. The screen
/// coming back claims again before then; only a screen that really went loses it.
nonisolated struct ScreenClaimRelease: Equatable {
    /// A toast's: it outlasts the camera cover's closing slide. The cover closes the moment a
    /// shot is taken, with "Posted · Undo" coming up as it slides away, and a claim given up
    /// under the camera started that toast over End Night, then jumped it up.
    static let toastGrace: TimeInterval = 1
    /// The tab bar's: past a cover's closing, so the bar never comes up under the camera and
    /// moves the night screen, and short enough that Back brings the bar straight away.
    static let tabBarGrace: TimeInterval = 0.3

    /// How long the claim outlives its screen, or the camera that covered it.
    let grace: TimeInterval
    /// The last time the claim was known to be needed: its screen leaving, or a night camera
    /// seen on screen since.
    private(set) var lastNeeded: Date

    init(leftAt: Date, grace: TimeInterval) {
        lastNeeded = leftAt
        self.grace = grace
    }

    /// Whether the claim goes at `now`. A night camera on screen holds it, and starts the
    /// grace again.
    mutating func isOver(cameraShowing: Bool, now: Date) -> Bool {
        if cameraShowing {
            lastNeeded = now
            return false
        }
        return now.timeIntervalSince(lastNeeded) >= grace
    }
}
