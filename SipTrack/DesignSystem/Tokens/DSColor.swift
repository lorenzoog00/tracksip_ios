import SwiftUI

/// The app's colours, named for what they mean. The app is dark only, so each is one value.
///
/// Amber (`accent`) is for the alcohol level and for something new the person has not seen
/// yet, and nothing else: not buttons, not decoration. "Live" is `success`. The colours of
/// the alcohol stages are information, in `Stage`, and reach screens through
/// `IntoxicationStage`.
nonisolated enum DSColor {
    static let background = rgb(0x000000)
    /// Groups, cards and controls that sit on the background.
    static let surface = rgb(0x1C1C1E)
    /// What sits on a surface: a neutral pill, an icon tile, the selected segment.
    static let surfaceRaised = rgb(0x2C2C2E)
    static let separator = rgb(0xFFFFFF, opacity: 0.08)

    static let textPrimary = rgb(0xFFFFFF)
    static let textSecondary = rgb(0xEBEBF5, opacity: 0.62)
    static let textTertiary = rgb(0xEBEBF5, opacity: 0.32)

    static let accent = rgb(0xF0A830)
    static let success = rgb(0x30D158)
    static let danger = rgb(0xFF453A)
    static let water = rgb(0x40AAFF)

    /// The primary button is white, with its label in the background colour.
    static let primaryFill = textPrimary
    static let onPrimary = background

    /// The seven alcohol stages, Sober to Danger, for `IntoxicationStage`. A stage's colour
    /// paints its BAC, its word and the camera on a live night. Sober is teal, so it never
    /// reads as live green; Danger is the one dark enough for white on it.
    nonisolated enum Stage {
        /// The same seven as 0xRRGGBB, for what leaves the app as text (`hex`): the Live
        /// Activity's colour and the BAC history the lock screen syncs.
        nonisolated enum RGB {
            static let sober: UInt32 = 0x5EE0C8
            static let buzzed: UInt32 = 0xFFD60A
            static let tipsy: UInt32 = 0xFFA502
            static let impaired: UInt32 = 0xFF6348
            static let drunk: UInt32 = 0xFF4757
            static let veryDrunk: UInt32 = 0xE0245E
            static let danger: UInt32 = 0xB71540
        }

        static let sober = DSColor.rgb(RGB.sober)
        static let buzzed = DSColor.rgb(RGB.buzzed)
        static let tipsy = DSColor.rgb(RGB.tipsy)
        static let impaired = DSColor.rgb(RGB.impaired)
        static let drunk = DSColor.rgb(RGB.drunk)
        static let veryDrunk = DSColor.rgb(RGB.veryDrunk)
        static let danger = DSColor.rgb(RGB.danger)

        /// "#5EE0C8".
        static func hex(_ value: UInt32) -> String {
            String(format: "#%06X", value & 0xFFFFFF)
        }

        /// Text and icons on the six lighter stages.
        static let onLight = DSColor.rgb(0x000000, opacity: 0.82)
        /// Text and icons on Danger.
        static let onDanger = DSColor.textPrimary
    }

    private static func rgb(_ value: UInt32, opacity: Double = 1) -> Color {
        Color(.sRGB,
              red: Double((value >> 16) & 0xFF) / 255,
              green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255,
              opacity: opacity)
    }
}
