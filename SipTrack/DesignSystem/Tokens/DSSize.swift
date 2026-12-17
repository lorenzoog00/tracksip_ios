import SwiftUI

/// The fixed measures of the components, from the approved mockup. Heights are minimums:
/// a control grows with its text.
nonisolated enum DSSize {
    /// The smallest area a control takes touches in, whatever it draws.
    static let touchTarget: CGFloat = 44
    /// A separator's thickness.
    static let hairline: CGFloat = 1

    static let button: CGFloat = 50
    static let pill: CGFloat = 30
    static let searchField: CGFloat = 38
    static let segmentedControl: CGFloat = 32
    static let iconButton: CGFloat = 34
    static let iconButtonSmall: CGFloat = 30
    static let iconTile: CGFloat = 30
    static let avatar: CGFloat = 38
    static let avatarLarge: CGFloat = 52
    /// A brand mark beside a button's label, such as Google's G.
    static let buttonMark: CGFloat = 20
    static let row: CGFloat = 56
    static let rowCompact: CGFloat = 44

    /// A `DSSparkline`: its height, the width of its line and the side of a mark under it.
    static let sparkline: CGFloat = 56
    static let sparklineStroke: CGFloat = 2.5
    static let sparklineMark: CGFloat = 5
    /// The least height of a field that takes several lines, such as a note.
    static let textArea: CGFloat = 88
}
