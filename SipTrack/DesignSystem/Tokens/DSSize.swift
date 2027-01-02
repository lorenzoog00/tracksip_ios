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
    /// An avatar as small as an icon: in the tab bar, or two overlapping in a row.
    static let avatarSmall: CGFloat = 24
    static let avatar: CGFloat = 38
    static let avatarLarge: CGFloat = 52
    /// A brand mark beside a button's label, such as Google's G.
    static let buttonMark: CGFloat = 20
    /// The photo at the top of someone's profile.
    static let avatarProfile: CGFloat = 112
    static let row: CGFloat = 56
    static let rowCompact: CGFloat = 44

    /// How far a photo is blurred when it is only the colour behind a screen.
    static let backdropBlur: CGFloat = 44
    /// The ring round a screen's one number, and the width of its line.
    static let ring: CGFloat = 156
    static let ringLine: CGFloat = 10
    /// The dot at the top of a night's curve on its card.
    static let peakDot: CGFloat = 7
    /// The circle of a shortcut to another part of the app.
    static let shortcut: CGFloat = 48
    /// The dot that says something is live, or new.
    static let dot: CGFloat = 8
    /// The smallest a red count is, round with one digit.
    static let badge: CGFloat = 17
    /// One of the dots under a carousel, the current page bright (`DSPageDots`).
    static let pageDot: CGFloat = 6
    /// A thin bar of progress, such as which photo of several is on show.
    static let progressLine: CGFloat = 2
    /// A card of a sideways list, at the default text size. It grows with the text, its
    /// width up to `carouselCardMaxWidth` so the next card still shows on a small phone.
    static let carouselCardWidth: CGFloat = 136
    static let carouselCardHeight: CGFloat = 176
    static let carouselCardMaxWidth: CGFloat = 280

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
    /// The height of a goal's progress bar.
    static let goalBar: CGFloat = 4
    /// The side of a colour swatch in a picker.
    static let swatch: CGFloat = 36
    /// A slider's track and its thumb, such as the night's ceiling.
    static let sliderTrack: CGFloat = 12
    static let sliderThumb: CGFloat = 20
    /// A notice's card at its widest, and the circle of its icon.
    static let notice: CGFloat = 340
    static let noticeIcon: CGFloat = 60
}
