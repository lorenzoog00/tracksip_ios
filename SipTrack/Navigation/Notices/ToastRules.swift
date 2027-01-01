import CoreGraphics
import Foundation

/// Which toast is up, and until when. The newest wins: a new toast replaces the one up,
/// and gets its own full time. VoiceOver focus on a toast holds it up until focus
/// leaves, when it gets its full time again. A notice or the update wall over it
/// holds it the same way.
nonisolated struct ToastQueue: Equatable {
    nonisolated struct Entry: Equatable {
        let id: UUID
        let duration: TimeInterval
        /// When it goes; nil while VoiceOver focus holds it, or while it isn't drawn.
        var expiresAt: Date?
    }

    private(set) var current: Entry?
    /// False while a notice or the update wall is up (`ToastLayering`).
    private(set) var isDrawn = true

    /// The least time a toast stays up while VoiceOver runs. A toast never takes focus,
    /// so reaching its button means swiping to the end of the screen.
    static let voiceOverSeconds: TimeInterval = 20

    /// How long a toast asked to stay up `seconds` stays: at least `voiceOverSeconds`
    /// while VoiceOver runs.
    static func duration(_ seconds: TimeInterval, voiceOverRunning: Bool) -> TimeInterval {
        voiceOverRunning ? max(seconds, voiceOverSeconds) : seconds
    }

    /// Puts toast `id` up for `duration`, in place of any toast already up.
    mutating func show(_ id: UUID, duration: TimeInterval, now: Date) {
        current = Entry(id: id, duration: duration, expiresAt: isDrawn ? now.addingTimeInterval(duration) : nil)
    }

    /// Toasts draw from now on, or none does. The one up waits while it can't be seen, so it
    /// never comes back for an instant, or goes with its Undo never offered.
    mutating func setDrawn(_ drawn: Bool, now: Date) {
        guard drawn != isDrawn else { return }
        isDrawn = drawn
        guard let entry = current else { return }
        current?.expiresAt = drawn ? now.addingTimeInterval(entry.duration) : nil
    }

    /// VoiceOver focus came onto toast `id`: it stays up until focus leaves.
    mutating func focus(_ id: UUID) {
        guard current?.id == id else { return }
        current?.expiresAt = nil
    }

    /// VoiceOver focus left toast `id`: its full time again, from `now`.
    mutating func unfocus(_ id: UUID, now: Date) {
        guard isDrawn, let entry = current, entry.id == id, entry.expiresAt == nil else { return }
        current?.expiresAt = now.addingTimeInterval(entry.duration)
    }

    /// Takes the toast down if its time is up. Returns whether it did.
    @discardableResult
    mutating func expire(now: Date) -> Bool {
        guard let expiresAt = current?.expiresAt, now >= expiresAt else { return false }
        current = nil
        return true
    }

    /// Takes toast `id` down; a newer toast up in its place stays.
    mutating func dismiss(_ id: UUID) {
        if current?.id == id { current = nil }
    }
}

/// How far above the bottom of the screen a toast sits. A screen with a bar along the
/// bottom (the tab bar, the camera's controls) claims its bar's height under a key of its
/// own while it is on screen, so a toast never lies over the bar's buttons: a thumb meant
/// for one of them must never land on Undo. The tallest claim wins; with none, the toast
/// sits at the bottom as before.
nonisolated struct ToastInsets: Equatable {
    private var claims: [String: CGFloat] = [:]

    /// The bottom inset toasts get, on top of their usual 8 pt gap.
    var bottom: CGFloat { claims.values.max() ?? 0 }

    /// `key`'s bar is `height` tall; zero or less withdraws the claim.
    mutating func raise(_ key: String, by height: CGFloat) {
        if height > 0 {
            claims[key] = height
        } else {
            claims[key] = nil
        }
    }

    mutating func lower(_ key: String) {
        claims[key] = nil
    }
}

/// Whether the toast up draws. Toasts draw in a window over the app's own, and notices and
/// the update wall draw in the app's window, under it, where a toast would sit on top of
/// them. So no toast draws while a notice (a safety warning above all) or the update wall is
/// up; the one it covers waits, and comes back for its full time when it goes.
nonisolated enum ToastLayering {
    static func draws(noticeUp: Bool, walled: Bool) -> Bool {
        !noticeUp && !walled
    }
}

/// Which touches the toast window takes: only those on the toast's card, so End Night, a
/// sheet or the camera's shutter under the rest of the window keep working. Anything
/// presented from the window itself, by code that went looking for the topmost window,
/// takes them all, so it is never left on screen and untouchable. While the app has a sheet
/// or a cover up (`appPresenting`), the toast takes none: a tap meant for the camera's Swap,
/// a Food tile or a drink row must never land on Undo, which isn't drawn then either.
nonisolated enum ToastTouches {
    static func taken(at point: CGPoint, card: CGRect?, presenting: Bool,
                      appPresenting: Bool = false) -> Bool {
        if presenting { return true }
        if appPresenting { return false }
        guard let card else { return false }
        return card.contains(point)
    }
}
