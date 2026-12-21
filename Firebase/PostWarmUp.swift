import Foundation

/// Waking `postNightPhoto` as a night camera opens, or the app comes back with a night
/// running, so the post a moment later lands on a warm server: at most once a minute.
nonisolated enum PostWarmUp {
    static let spacing: TimeInterval = 60

    static func isDue(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= spacing || now < last
    }
}
