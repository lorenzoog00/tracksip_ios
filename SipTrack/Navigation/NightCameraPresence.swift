import Foundation

/// How many night cameras are on screen, from any of the three ways in (the hub, the night
/// screen, the lock-screen button), so the lock-screen button never opens a second camera
/// over one already up: two capture sessions at once fail or keep pausing each other.
enum NightCameraPresence {
    private static var onScreen: Set<UUID> = []
    /// Run once the last camera has gone (`whenGone`).
    private static var waiting: [() -> Void] = []

    static var isShowing: Bool { !onScreen.isEmpty }

    static func appeared(_ id: UUID) {
        onScreen.insert(id)
    }

    static func disappeared(_ id: UUID) {
        onScreen.remove(id)
        guard onScreen.isEmpty, !waiting.isEmpty else { return }
        let due = waiting
        waiting = []
        due.forEach { $0() }
    }

    /// `action` now with no night camera up, or once the last one has gone: "Posted · Undo"
    /// never comes up over the camera, where it would draw without its Undo and gain it as
    /// the camera left.
    static func whenGone(_ action: @escaping () -> Void) {
        if onScreen.isEmpty {
            action()
        } else {
            waiting.append(action)
        }
    }
}
