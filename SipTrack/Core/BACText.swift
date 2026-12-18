import Foundation

/// How a BAC is written where it is read at a glance: the night's number, the live pill, the
/// Nights card. Two decimals, rounded down, so the number never shows a stage's lower bound
/// before the stage changes: 0.049 reads "0.04" (Buzzed) and 0.05 is Tipsy. Warnings, limits
/// and charts keep their own exact formats.
nonisolated enum BACText {
    static func friendly(_ bac: Double) -> String {
        guard bac.isFinite, bac > 0 else { return "0.00" }
        // The nudge keeps 0.29 from landing on 28.999… and reading 0.28.
        let hundredths = (bac * 100 + 1e-9).rounded(.down)
        return String(format: "%.2f", hundredths / 100)
    }
}
