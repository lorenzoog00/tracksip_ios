import SwiftUI

/// How the app moves: the few animations a change may take, so the same kind of change moves
/// the same way wherever it is. Springs carry on from wherever the thing is when a new
/// change arrives, so a second tap never makes it jump; none of them bounces, the way the
/// system's own bars and sheets do not.
nonisolated enum DSMotion {
    /// A control let go, easing back. Going down it answers in its first frame, with none.
    static var press: Animation { .easeOut(duration: 0.15) }
    /// A small change in place: a selection moving to another item, a mark lifting.
    static var snap: Animation { .spring(response: 0.26, dampingFraction: 0.86) }
    /// Something coming to rest: a mark landing, a bar or a banner arriving.
    static var settle: Animation { .spring(response: 0.32, dampingFraction: 0.9) }
    /// Something held under a moving finger.
    static var follow: Animation { .interactiveSpring(response: 0.15, dampingFraction: 0.86) }
    /// A change of colour or opacity alone, and what Reduce Motion gets instead of movement.
    static var fade: Animation { .easeOut(duration: 0.2) }
}
