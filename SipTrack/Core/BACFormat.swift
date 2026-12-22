import Foundation

/// How a BAC is written, everywhere: the app, the Lock Screen, the Watch and the coach's
/// payload. Compiled by the widget extension and the Watch app too (their exception sets in
/// the project), so it imports nothing but Foundation. Nothing negative or not finite is
/// written: it reads as zero.
nonisolated enum BACFormat {
    enum Style {
        /// "0.094": three places, the level the night, its summary and the feed show.
        case precise
        /// "0.04": two places rounded down, where the level is read at a glance (the night's
        /// number, the live pill, the Nights card), so it never shows a stage's lower bound
        /// before the stage changes: 0.049 reads "0.04" (Buzzed) and 0.05 is Tipsy.
        case glance
        /// "0.08": two places, a limit, a ceiling or a step of a chart's scale.
        case limit
    }

    /// "0.094".
    static func text(_ bac: Double, _ style: Style = .precise) -> String {
        let value = bac.isFinite ? max(0, bac) : 0
        switch style {
        case .precise: return String(format: "%.3f", value)
        case .limit: return String(format: "%.2f", value)
        case .glance:
            // The nudge keeps 0.29 from landing on 28.999… and reading 0.28.
            return String(format: "%.2f", (value * 100 + 1e-9).rounded(.down) / 100)
        }
    }

    /// "0.094%".
    static func percent(_ bac: Double, _ style: Style = .precise) -> String {
        text(bac, style) + "%"
    }

    /// "0.094 percent", for VoiceOver.
    static func spoken(_ bac: Double, _ style: Style = .precise) -> String {
        String(localized: "\(text(bac, style)) percent")
    }
}
