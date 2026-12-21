import Foundation

/// The spine's dot gliding from one moment to the next on a story card.
struct SpineSweep {
    static let duration = 0.30
    let from: Date
    let to: Date
    let started: Date

    func date(at frame: Date) -> Date {
        let progress = min(1, max(0, frame.timeIntervalSince(started) / Self.duration))
        let eased = progress * progress * (3 - 2 * progress)
        return from.addingTimeInterval(to.timeIntervalSince(from) * eased)
    }

    /// Returns once a glide has had its time, or throws if it was cancelled.
    static func played() async throws {
        try await Task.sleep(for: .seconds(duration))
    }
}
