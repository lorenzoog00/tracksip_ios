import SwiftUI

/// How the app moves: the few animations a change may take, so the same kind of change moves
/// the same way wherever it is. Springs carry on from wherever the thing is when a new
/// change arrives, so a second tap never makes it jump; none of them bounces, the way the
/// system's own bars and sheets do not.
nonisolated enum DSMotion {
    /// A control under a finger: none going down, so it answers in its first frame, and an
    /// ease back when let go.
    static func press(_ isPressed: Bool) -> Animation? { isPressed ? nil : .easeOut(duration: 0.15) }
    /// A small change in place: a selection moving to another item, a mark lifting.
    static var snap: Animation { .spring(response: 0.26, dampingFraction: 0.86) }
    /// Something coming to rest: a mark landing, a bar, a banner or a small card arriving.
    static var settle: Animation { .spring(response: 0.32, dampingFraction: 0.9) }
    /// A long way or a lot of the screen: a card filling the screen, a list making room, a panel moving.
    static var travel: Animation { .spring(response: 0.42, dampingFraction: 0.9) }
    /// Something held under a moving finger.
    static var follow: Animation { .interactiveSpring(response: 0.15, dampingFraction: 0.86) }
    /// A change of colour or opacity alone, and what Reduce Motion gets instead of movement.
    static var fade: Animation { .easeOut(duration: 0.2) }
    /// A scroll the app makes by itself, as back to the top. Under Reduce Motion it jumps.
    static var scroll: Animation { .easeInOut(duration: 0.35) }
    /// A transition in and out by an edge, fading; under Reduce Motion only the fade.
    static func slide(from edge: Edge, reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }
}
