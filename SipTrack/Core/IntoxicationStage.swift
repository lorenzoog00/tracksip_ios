import SwiftUI

struct IntoxicationStage {
    let name: String
    let minBAC: Double
    let maxBAC: Double
    let color: Color
    /// `color` as "#RRGGBB", for the Live Activity and the synced BAC history.
    let colorHex: String
    /// Text and icons on `color`: dark on every stage but Danger, which takes white.
    let onColor: Color
    let blurb: String

    var range: ClosedRange<Double> { minBAC...maxBAC }
}

extension IntoxicationStage {
    static let all: [IntoxicationStage] = [
        IntoxicationStage(name: "Sober",      minBAC: 0.00, maxBAC: 0.02, color: DSColor.Stage.sober, colorHex: DSColor.Stage.hex(DSColor.Stage.RGB.sober), onColor: DSColor.Stage.onLight, blurb: "No noticeable effects."),
        IntoxicationStage(name: "Buzzed",     minBAC: 0.02, maxBAC: 0.05, color: DSColor.Stage.buzzed, colorHex: DSColor.Stage.hex(DSColor.Stage.RGB.buzzed), onColor: DSColor.Stage.onLight, blurb: "Mild relaxation, slight mood lift."),
        IntoxicationStage(name: "Tipsy",      minBAC: 0.05, maxBAC: 0.08, color: DSColor.Stage.tipsy, colorHex: DSColor.Stage.hex(DSColor.Stage.RGB.tipsy), onColor: DSColor.Stage.onLight, blurb: "Lowered inhibitions, slowed reaction time."),
        IntoxicationStage(name: "Impaired",   minBAC: 0.08, maxBAC: 0.15, color: DSColor.Stage.impaired, colorHex: DSColor.Stage.hex(DSColor.Stage.RGB.impaired), onColor: DSColor.Stage.onLight, blurb: "Slurred speech, impaired coordination. Do not drive."),
        IntoxicationStage(name: "Drunk",      minBAC: 0.15, maxBAC: 0.25, color: DSColor.Stage.drunk, colorHex: DSColor.Stage.hex(DSColor.Stage.RGB.drunk), onColor: DSColor.Stage.onLight, blurb: "Balance issues, memory lapses."),
        IntoxicationStage(name: "Very Drunk", minBAC: 0.25, maxBAC: 0.35, color: DSColor.Stage.veryDrunk, colorHex: DSColor.Stage.hex(DSColor.Stage.RGB.veryDrunk), onColor: DSColor.Stage.onLight, blurb: "Confusion, blackout risk."),
        IntoxicationStage(name: "Danger",     minBAC: 0.35, maxBAC: 0.50, color: DSColor.Stage.danger, colorHex: DSColor.Stage.hex(DSColor.Stage.RGB.danger), onColor: DSColor.Stage.onDanger, blurb: "Risk of alcohol poisoning. Seek help immediately."),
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
