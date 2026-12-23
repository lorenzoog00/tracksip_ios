import Foundation

/// A band of BAC with its name and what it feels like. Its colours (`color`, `colorHex`,
/// `onColor`) come from the design system, by `level`: `IntoxicationStage+Color.swift`.
struct IntoxicationStage {
    /// Which of the stages this is, from the lowest.
    nonisolated enum Level {
        case sober, buzzed, tipsy, impaired, drunk, veryDrunk, danger
    }

    let level: Level
    let name: String
    let minBAC: Double
    let maxBAC: Double
    let blurb: String

    var range: ClosedRange<Double> { minBAC...maxBAC }
}

extension IntoxicationStage {
    static let all: [IntoxicationStage] = [
        IntoxicationStage(level: .sober,     name: String(localized: "Sober"),      minBAC: 0.00, maxBAC: 0.02, blurb: String(localized: "No noticeable effects.")),
        IntoxicationStage(level: .buzzed,    name: String(localized: "Buzzed"),     minBAC: 0.02, maxBAC: 0.05, blurb: String(localized: "Mild relaxation, slight mood lift.")),
        IntoxicationStage(level: .tipsy,     name: String(localized: "Tipsy"),      minBAC: 0.05, maxBAC: 0.08, blurb: String(localized: "Lowered inhibitions, slowed reaction time.")),
        IntoxicationStage(level: .impaired,  name: String(localized: "Impaired"),   minBAC: 0.08, maxBAC: 0.15, blurb: String(localized: "Slurred speech, impaired coordination. Do not drive.")),
        IntoxicationStage(level: .drunk,     name: String(localized: "Drunk"),      minBAC: 0.15, maxBAC: 0.25, blurb: String(localized: "Balance issues, memory lapses.")),
        IntoxicationStage(level: .veryDrunk, name: String(localized: "Very Drunk"), minBAC: 0.25, maxBAC: 0.35, blurb: String(localized: "Confusion, blackout risk.")),
        IntoxicationStage(level: .danger,    name: String(localized: "Danger"),     minBAC: 0.35, maxBAC: 0.50, blurb: String(localized: "Risk of alcohol poisoning. Seek help immediately.")),
    ]

    static func stage(for bac: Double) -> IntoxicationStage {
        all.last(where: { bac >= $0.minBAC }) ?? all[0]
    }

    /// How full the night screen's glass is, 0...1. Every level gets the same height, so the
    /// low ones, where most nights are, stay readable.
    static func glassFill(for bac: Double) -> Double {
        guard bac.isFinite, bac > 0, let index = all.lastIndex(where: { bac >= $0.minBAC }) else { return 0 }
        let level = all[index]
        let within = min(1, (bac - level.minBAC) / (level.maxBAC - level.minBAC))
        return (Double(index) + within) / Double(all.count)
    }
}
