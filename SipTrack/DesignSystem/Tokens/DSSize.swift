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
    static let row: CGFloat = 56
    static let rowCompact: CGFloat = 44

    /// A `DSSparkline`: its height, the width of its line and the side of a mark under it.
    static let sparkline: CGFloat = 56
    static let sparklineStroke: CGFloat = 2.5
    static let sparklineMark: CGFloat = 5
    /// The plot of a chart in a card, such as the weekly bars of Stats.
    static let chart: CGFloat = 160
    /// The column of names before the bars of a list such as drinks by type.
    static let typeLabel: CGFloat = 88
    /// A day of a month's grid.
    static let calendarDay: CGFloat = 40
    /// The least height of a field that takes several lines, such as a note.
    static let textArea: CGFloat = 88
}
