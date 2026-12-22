import Foundation

/// How a night's numbers are written, the same on the night in progress, its Summary and Stats.
nonisolated enum NightFormat {
    /// "2.4": standard drinks, glasses, a pace.
    static func decimal(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    /// "5h 30m", or "45m" under an hour. Never less than a minute.
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        guard minutes >= 60 else { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }
}
