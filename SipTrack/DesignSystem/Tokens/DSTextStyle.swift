import SwiftUI

/// The seven type styles. One typeface, SF Pro: no serif, no tracked capitals. A BAC that a
/// screen is about takes SF Pro Rounded (`dsNumber`), the friendly numerals. Each size is
/// the one at the default text size and grows with the person's text size.
nonisolated enum DSTextStyle: CaseIterable, Sendable {
    /// The one number a screen is about.
    case display
    /// A screen's title.
    case largeTitle
    /// A section's title, and the value in a stat cell.
    case title
    /// A button's label, a navigation bar's title.
    case headline
    /// Reading text and a row's title.
    case body
    /// A secondary detail under or beside something.
    case footnote
    /// A section's label, in capitals.
    case caption

    var size: CGFloat {
        switch self {
        case .display: 48
        case .largeTitle: 28
        case .title: 20
        case .headline: 16
        case .body: 15
        case .footnote: 13
        case .caption: 12
        }
    }

    var weight: Font.Weight {
        switch self {
        case .display, .largeTitle: .heavy
        case .title: .bold
        case .headline, .caption: .semibold
        case .body, .footnote: .regular
        }
    }

    var isUppercase: Bool {
        switch self {
        case .caption: true
        default: false
        }
    }

    /// The system style whose growth with the text size this one follows: the nearest in
    /// size, so the large styles grow less than the small ones, as the system's do.
    var scalesWith: Font.TextStyle {
        switch self {
        case .display: .largeTitle
        case .largeTitle: .title
        case .title: .title3
        case .headline: .headline
        case .body: .subheadline
        case .footnote: .footnote
        case .caption: .caption
        }
    }
}

/// Sets a text style on what it wraps, at the size the person's text size asks for.
struct DSTextStyleModifier: ViewModifier {
    private let style: DSTextStyle
    private let weight: Font.Weight
    private let color: Color?
    private let design: Font.Design
    @ScaledMetric private var size: CGFloat

    init(_ style: DSTextStyle, weight: Font.Weight? = nil, color: Color? = nil, design: Font.Design = .default) {
        self.style = style
        self.weight = weight ?? style.weight
        self.color = color
        self.design = design
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.scalesWith)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let styled = content
            .font(.system(size: size, weight: weight, design: design))
            .textCase(style.isUppercase ? .uppercase : nil)
        if let color {
            styled.foregroundStyle(color)
        } else {
            styled
        }
    }
}

extension View {
    /// One of the seven type styles. `weight` replaces the style's own where a design calls
    /// for it (a person's name in a row is `body` in semibold). Numbers that change or line
    /// up add `.monospacedDigit()`; the monospaced font is not used. `color` is one of
    /// `DSColor`'s, set with the style so the two stay on one line; without it the text
    /// keeps the colour around it.
    func dsText(_ style: DSTextStyle, weight: Font.Weight? = nil, color: Color? = nil) -> some View {
        modifier(DSTextStyleModifier(style, weight: weight, color: color))
    }

    /// A BAC in one of the type styles, in SF Pro Rounded with digits of one width, so it
    /// reads friendly and does not jump as it changes. Write it with `BACFormat`.
    func dsNumber(_ style: DSTextStyle, weight: Font.Weight? = nil, color: Color? = nil) -> some View {
        modifier(DSTextStyleModifier(style, weight: weight, color: color, design: .rounded))
            .monospacedDigit()
    }

    /// Type sized by the picture it sits in rather than by the person's text size: the BAC
    /// on a story card, which scales with the card, the same in the player and the video.
    func dsPictureFont(size: CGFloat, weight: Font.Weight = .regular,
                       design: Font.Design = .default) -> some View {
        font(.system(size: size, weight: weight, design: design))
    }
}
