import SwiftUI

/// The colours of a stage, from `DSColor.Stage`. They live here so `Core/` stays free of
/// SwiftUI.
extension IntoxicationStage {
    nonisolated var color: Color {
        switch level {
        case .sober: DSColor.Stage.sober
        case .buzzed: DSColor.Stage.buzzed
        case .tipsy: DSColor.Stage.tipsy
        case .impaired: DSColor.Stage.impaired
        case .drunk: DSColor.Stage.drunk
        case .veryDrunk: DSColor.Stage.veryDrunk
        case .danger: DSColor.Stage.danger
        }
    }

    /// `color` for text and lines on black or on a card: every stage's own but Danger's.
    nonisolated var colorOnDark: Color {
        level == .danger ? DSColor.Stage.dangerOnDark : color
    }

    /// `color` as "#RRGGBB", for the Live Activity and the synced BAC history.
    nonisolated var colorHex: String {
        DSColor.Stage.hex(rgb)
    }

    /// Text and icons on `color`: dark on every stage but Danger, which takes white.
    nonisolated var onColor: Color {
        level == .danger ? DSColor.Stage.onDanger : DSColor.Stage.onLight
    }

    private nonisolated var rgb: UInt32 {
        switch level {
        case .sober: DSColor.Stage.RGB.sober
        case .buzzed: DSColor.Stage.RGB.buzzed
        case .tipsy: DSColor.Stage.RGB.tipsy
        case .impaired: DSColor.Stage.RGB.impaired
        case .drunk: DSColor.Stage.RGB.drunk
        case .veryDrunk: DSColor.Stage.RGB.veryDrunk
        case .danger: DSColor.Stage.RGB.danger
        }
    }
}
