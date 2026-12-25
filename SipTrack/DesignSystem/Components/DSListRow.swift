import SwiftUI

nonisolated enum DSListRowSize {
    /// A person, or anything with a second line.
    case regular
    /// One line: a setting, a timeline entry.
    case compact

    var minHeight: CGFloat {
        switch self {
        case .regular: DSSize.row
        case .compact: DSSize.rowCompact
        }
    }

    var verticalPadding: CGFloat {
        switch self {
        case .regular: DSSpacing.s
        case .compact: DSSpacing.xs
        }
    }
}

/// What ends a row, after anything in `trailing`. It stays at the trailing edge at every
/// text size and VoiceOver skips it.
nonisolated enum DSListAccessory: Equatable {
    case none
    /// The row opens something.
    case chevron
    /// Another hint, such as "line.3.horizontal" on a row that can be dragged.
    case symbol(String)
}

/// A row of a `DSListGroup`: something leading (a `DSAvatar`, a `DSIconTile`), a title with
/// an optional second line, and something trailing (a pill, a `DSListValue`).
///
/// The row only lays itself out. A row that opens something goes inside a `Button` or a
/// `NavigationLink` with `.buttonStyle(.dsListRow)`. Name the closures when you pass one
/// (`leading:` or `trailing:`), since either can come alone.
///
/// At the accessibility text sizes the text wraps and `trailing` moves under it, so a name
/// is never squeezed out by its button.
struct DSListRow<Leading: View, Trailing: View>: View {
    private let title: String
    private let subtitle: Text?
    private let size: DSListRowSize
    private let titleWeight: Font.Weight
    private let subtitleLineLimit: Int?
    private let titleLineLimit: Int?
    private let accessory: DSListAccessory
    private let leading: Leading
    private let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// - Parameters:
    ///   - subtitle: A `Text`, so that part of it can carry its own colour ("Live" in green).
    ///   - titleWeight: `.semibold` for a person's name; a setting keeps the default.
    ///   - subtitleLineLimit: `nil` lets a longer explanation wrap.
    ///   - titleLineLimit: `nil` lets a title the person wrote, such as a night's name, wrap.
    init(_ title: String, subtitle: Text? = nil, size: DSListRowSize = .regular,
         titleWeight: Font.Weight = .medium, subtitleLineLimit: Int? = 1, titleLineLimit: Int? = 1,
         accessory: DSListAccessory = .none,
         @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.size = size
        self.titleWeight = titleWeight
        self.subtitleLineLimit = subtitleLineLimit
        self.titleLineLimit = titleLineLimit
        self.accessory = accessory
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: DSSpacing.s) {
            leading
            arrangement {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .dsText(.body, weight: titleWeight)
                        .foregroundStyle(DSColor.textPrimary)
                        .lineLimit(isStacked ? nil : titleLineLimit)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle {
                        subtitle
                            .dsText(.footnote)
                            .foregroundStyle(DSColor.textSecondary)
                            .lineLimit(isStacked ? nil : subtitleLineLimit)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            accessoryView
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, size.verticalPadding)
        .frame(minHeight: size.minHeight)
    }

    private var isStacked: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    /// The text beside what trails it, or over it at the accessibility text sizes.
    private var arrangement: AnyLayout {
        isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xs))
            : AnyLayout(HStackLayout(spacing: DSSpacing.s))
    }

    @ViewBuilder
    private var accessoryView: some View {
        switch accessory {
        case .none:
            EmptyView()
        case .chevron:
            accessorySymbol("chevron.right")
        case .symbol(let name):
            accessorySymbol(name)
        }
    }

    private func accessorySymbol(_ name: String) -> some View {
        Image(systemName: name)
            .dsText(.footnote, weight: .semibold)
            .foregroundStyle(DSColor.textTertiary)
            .accessibilityHidden(true)
    }
}

extension DSListRow where Leading == EmptyView {
    init(_ title: String, subtitle: Text? = nil, size: DSListRowSize = .regular,
         titleWeight: Font.Weight = .medium, subtitleLineLimit: Int? = 1, titleLineLimit: Int? = 1,
         accessory: DSListAccessory = .none,
         @ViewBuilder trailing: () -> Trailing) {
        self.init(title, subtitle: subtitle, size: size, titleWeight: titleWeight,
                  subtitleLineLimit: subtitleLineLimit, titleLineLimit: titleLineLimit, accessory: accessory,
                  leading: { EmptyView() }, trailing: trailing)
    }
}

extension DSListRow where Trailing == EmptyView {
    init(_ title: String, subtitle: Text? = nil, size: DSListRowSize = .regular,
         titleWeight: Font.Weight = .medium, subtitleLineLimit: Int? = 1, titleLineLimit: Int? = 1,
         accessory: DSListAccessory = .none,
         @ViewBuilder leading: () -> Leading) {
        self.init(title, subtitle: subtitle, size: size, titleWeight: titleWeight,
                  subtitleLineLimit: subtitleLineLimit, titleLineLimit: titleLineLimit, accessory: accessory,
                  leading: leading, trailing: { EmptyView() })
    }
}

extension DSListRow where Leading == EmptyView, Trailing == EmptyView {
    init(_ title: String, subtitle: Text? = nil, size: DSListRowSize = .regular,
         titleWeight: Font.Weight = .medium, subtitleLineLimit: Int? = 1, titleLineLimit: Int? = 1,
         accessory: DSListAccessory = .none) {
        self.init(title, subtitle: subtitle, size: size, titleWeight: titleWeight,
                  subtitleLineLimit: subtitleLineLimit, titleLineLimit: titleLineLimit, accessory: accessory,
                  leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

/// A value at the end of a row: "72 kg", "11:52 PM".
struct DSListValue: View {
    private let value: String

    init(_ value: String) {
        self.value = value
    }

    var body: some View {
        Text(value)
            .dsText(.body)
            .monospacedDigit()
            .foregroundStyle(DSColor.textSecondary)
    }
}

/// The small square with an icon that starts a settings row.
struct DSIconTile: View {
    nonisolated enum Style {
        case standard
        /// White with a dark icon, for the one row a group wants noticed.
        case inverted

        var foreground: Color {
            switch self {
            case .standard: DSColor.textPrimary
            case .inverted: DSColor.onPrimary
            }
        }

        var background: Color {
            switch self {
            case .standard: DSColor.surfaceRaised
            case .inverted: DSColor.primaryFill
            }
        }
    }

    private let systemName: String
    private let style: Style
    private let tint: Color?

    /// - Parameter tint: The icon's colour where it means something: `DSColor.water` on a
    ///   row about water. Leave it out otherwise.
    init(systemName: String, style: Style = .standard, tint: Color? = nil) {
        self.systemName = systemName
        self.style = style
        self.tint = tint
    }

    var body: some View {
        Image(systemName: systemName)
            .dsText(.body, weight: .medium)
            .dynamicTypeSize(.large)
            .foregroundStyle(tint ?? style.foreground)
            .frame(width: DSSize.iconTile, height: DSSize.iconTile)
            .background(style.background, in: RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// For a `Button` or `NavigationLink` whose label is a `DSListRow`: the whole row takes the
/// touch, lightens as the finger lands and eases back when let go. A row that sits on the
/// page rather than in a group names its own two fills. Only the held fill's opacity eases:
/// with a fill's frame on the press too, a row that grows on its tap would leave it behind.
struct DSListRowButtonStyle: ButtonStyle {
    var resting = DSColor.surface
    var held = DSColor.surfaceRaised

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(held.animation(DSMotion.press(configuration.isPressed)) { $0.opacity(configuration.isPressed ? 1 : 0) })
            .background(resting)
    }
}

extension ButtonStyle where Self == DSListRowButtonStyle {
    static var dsListRow: DSListRowButtonStyle { DSListRowButtonStyle() }
}
