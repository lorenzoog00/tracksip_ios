import Foundation

/// How far the night's latest drink is into the time it usually takes
/// (`DrinkType.drinkingMinutes`).
nonisolated struct DrinkTime: Equatable, Sendable {
    let startedAt: Date
    let minutes: Double

    /// 0 as the drink is logged, 1 once its time is up.
    func share(at now: Date) -> Double {
        guard minutes > 0 else { return 1 }
        return min(1, max(0, now.timeIntervalSince(startedAt) / (minutes * 60)))
    }

    /// How often the bar moves on: a step too small to see, but never more than one a second.
    var step: Duration { .seconds(min(10, max(1, minutes * 60 / 200))) }

    /// The share every `step`, until the time is up.
    func shares() -> AsyncStream<Double> {
        AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: step)
                    guard !Task.isCancelled else { break }
                    let share = share(at: Date())
                    continuation.yield(share)
                    if share >= 1 { break }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Where a share is, in words: the bar shows no numbers.
    static func word(_ share: Double) -> String {
        switch share {
        case ..<0.3: return String(localized: "Just started")
        case ..<0.7: return String(localized: "Halfway")
        case ..<1: return String(localized: "Almost there")
        default: return String(localized: "No rush")
        }
    }

    /// "Your gin & tonic": the app's own drinks in lower case, the rest as they were typed.
    static func title(name: String, isPreset: Bool) -> String {
        let isAllCaps = name == name.uppercased()
        return String(localized: "Your \(isPreset && !isAllCaps ? name.lowercased() : name)")
    }
}
