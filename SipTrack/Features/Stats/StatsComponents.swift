import SwiftUI

/// A block of Stats that is not a list or a table: a chart and the words round it, on a
/// surface with the corners of a list group.
struct StatsCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DSSpacing.m)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }
}

/// How strongly a bar of a `StatsBarList` is drawn.
enum StatsBarEmphasis {
    /// The one bar the block is about: the busiest weekday.
    case top
    case regular
    /// Nothing behind it.
    case empty

    var color: Color {
        switch self {
        case .top: DSColor.textPrimary
        case .regular: DSColor.textSecondary
        case .empty: DSColor.separator
        }
    }
}

/// One row of a `StatsBarList`.
struct StatsBarRow: Identifiable {
    let id: String
    let label: String
    /// How far the bar reaches, 0...1.
    let fraction: Double
    let value: String
    let emphasis: StatsBarEmphasis
}

/// Bars that run across, one a row, with what each is before it and its number after:
/// drinks by weekday, drinks by type. At the accessibility text sizes the label and the
/// number sit over the bar, so neither is cut.
struct StatsBarList: View {
    private let rows: [StatsBarRow]
    @ScaledMetric private var labelWidth: CGFloat
    /// Room for the number after each bar, so the bars end together.
    @ScaledMetric(relativeTo: .footnote) private var valueWidth: CGFloat = 32
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// - Parameter labelWidth: Room for the longest label at the default text size; it
    ///   grows with the text.
    init(rows: [StatsBarRow], labelWidth: CGFloat) {
        self.rows = rows
        _labelWidth = ScaledMetric(wrappedValue: labelWidth, relativeTo: .subheadline)
    }

    var body: some View {
        VStack(spacing: DSSpacing.s) {
            ForEach(rows) { row in
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                            HStack(alignment: .firstTextBaseline) {
                                label(row)
                                Spacer(minLength: DSSpacing.xs)
                                value(row)
                            }
                            bar(row)
                        }
                    } else {
                        HStack(spacing: DSSpacing.s) {
                            label(row)
                                .frame(width: labelWidth, alignment: .leading)
                            bar(row)
                            value(row)
                                .frame(minWidth: valueWidth, alignment: .trailing)
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.label)
                .accessibilityValue(row.value)
            }
        }
    }

    private func label(_ row: StatsBarRow) -> some View {
        Text(row.label)
            .dsText(.body, weight: row.emphasis == .top ? .semibold : .regular)
            .foregroundStyle(row.emphasis == .top ? DSColor.textPrimary : DSColor.textSecondary)
            .lineLimit(1)
    }

    private func value(_ row: StatsBarRow) -> some View {
        Text(row.value)
            .dsText(.footnote, weight: .semibold)
            .monospacedDigit()
            .foregroundStyle(row.emphasis == .top ? DSColor.textPrimary : DSColor.textSecondary)
            .lineLimit(1)
            .fixedSize()
    }

    private func bar(_ row: StatsBarRow) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(DSColor.separator)
                Capsule()
                    .fill(row.emphasis.color)
                    .frame(width: geometry.size.width * min(max(row.fraction, 0), 1))
            }
        }
        .frame(height: DSSpacing.xs)
    }
}

extension View {
    /// The words on a chart's axes: small and quiet, and growing only a little with the text
    /// size, so they never run into each other.
    func statsAxisLabel() -> some View {
        dsText(.footnote)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundStyle(DSColor.textTertiary)
    }
}

/// The month at the top of Monthly and the Calendar, between the buttons that step it.
struct MonthStepper: View {
    private let title: String
    private let canGoBack: Bool
    private let canGoForward: Bool
    private let onStep: (Int) -> Void

    init(title: String, canGoBack: Bool = true, canGoForward: Bool = true, onStep: @escaping (Int) -> Void) {
        self.title = title
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.onStep = onStep
    }

    var body: some View {
        HStack(spacing: DSSpacing.s) {
            DSIconButton(systemName: "chevron.left", label: "Previous month") { onStep(-1) }
                .disabled(!canGoBack)
            Text(title)
                .dsText(.headline)
                .foregroundStyle(DSColor.textPrimary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            DSIconButton(systemName: "chevron.right", label: "Next month") { onStep(1) }
                .disabled(!canGoForward)
        }
        .padding(.vertical, DSSpacing.xs)
    }
}

/// A night that stands out, with its date and its drinks: the record of all time, the best
/// of a month.
struct StatsNightRow: View {
    private let name: String
    private let date: Date
    private let drinks: Int

    init(name: String, date: Date, drinks: Int) {
        self.name = name
        self.date = date
        self.drinks = drinks
    }

    var body: some View {
        DSListGroup {
            DSListRow(name, subtitle: Text(date.formatted(date: .abbreviated, time: .omitted)),
                      titleLineLimit: nil, trailing: {
                DSListValue(StatsFormat.drinks(drinks))
            })
        }
    }
}
