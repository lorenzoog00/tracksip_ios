import SwiftUI

/// The app's colours, named for what they mean. The app is dark only, so each is one value.
///
/// Amber (`accent`) is for the alcohol level and for something new the person has not seen
/// yet, and nothing else: not buttons, not decoration. "Live" is `success`. The colours of
/// the alcohol stages are information and stay in `IntoxicationStage`.
nonisolated enum DSColor {
    // The ones the Lock Screen, the Dynamic Island and the Watch share are set in `Glance`.
    static let background = Glance.background
    /// Groups, cards and controls that sit on the background.
    static let surface = Glance.surface
    /// What sits on a surface: a neutral pill, an icon tile, the selected segment.
    static let surfaceRaised = Color(rgb: 0x2C2C2E)
    static let separator = Color(rgb: 0xFFFFFF, opacity: 0.08)

    static let textPrimary = Glance.textPrimary
    static let textSecondary = Glance.textSecondary
    static let textTertiary = Color(rgb: 0xEBEBF5, opacity: 0.32)

    static let accent = Glance.accent
    static let success = Glance.success
    static let danger = Glance.danger
    static let water = Glance.water

    /// The primary button is white, with its label in the background colour.
    static let primaryFill = textPrimary
    static let onPrimary = background
}
