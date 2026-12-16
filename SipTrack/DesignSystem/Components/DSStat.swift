import SwiftUI

/// What a number is about, which is the only thing that colours it.
nonisolated enum DSStatTone {
    case neutral
    /// An alcohol level: the one use of amber for a number.
    case alcohol
    case water

    var color: Color {
        switch self {
        case .neutral: DSColor.textPrimary
        case .alcohol: DSColor.accent
        case .water: DSColor.water
        }
    }
}

/// The one number a screen is about, with what it is above and a detail below.
struct DSStatHero: View {
    private let label: String
    private let value: String
    private let detail: Text?
    private let tone: DSStatTone

    init(label: String, value: String, detail: Text? = nil, tone: DSStatTone = .alcohol) {
        self.label = label
        self.value = value
        self.detail = detail
        self.tone = tone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .dsText(.footnote, weight: .medium)
                .foregroundStyle(DSColor.textSecondary)
            Text(value)
                .dsText(.display)
                .monospacedDigit()
                .foregroundStyle(tone.color)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let detail {
                detail
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DSSpacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

/// One number of a `DSStatGrid`, with what it is under it.
struct DSStatCell: View {
    private let value: String
    private let label: String
    private let tone: DSStatTone

    init(value: String, label: String, tone: DSStatTone = .neutral) {
        self.value = value
        self.label = label
        self.tone = tone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value)
                .dsText(.title)
                .monospacedDigit()
                .foregroundStyle(tone.color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

/// How the cells of a `DSStatGrid` fall into rows.
nonisolated enum DSStatGridLayout {
    /// Two cells to a row; one at the accessibility text sizes, where two no longer fit.
    static func columns(isAccessibilitySize: Bool) -> Int {
        isAccessibilitySize ? 1 : 2
    }

    /// The cells' positions row by row. The last row is filled out, so a position can be
    /// past the last cell: the grid draws an empty cell there.
    static func rows(count: Int, columns: Int) -> [[Int]] {
        guard count > 0, columns > 0 else { return [] }
        return stride(from: 0, to: count, by: columns).map { start in
            Array(start..<(start + columns))
        }
    }
}

/// A table of numbers: `DSStatCell`s, two to a row, in one rounded group.
struct DSStatGrid<Content: View>: View {
    private let content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        Group(subviews: content) { cells in
            VStack(spacing: DSSize.hairline) {
                ForEach(rows(for: cells.count), id: \.self) { row in
                    HStack(spacing: DSSize.hairline) {
                        ForEach(row, id: \.self) { position in
                            Group {
                                if position < cells.count {
                                    cells[position]
                                } else {
                                    Color.clear
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .background(DSColor.surface)
                        }
                    }
                    // The row is as tall as its tallest cell, and every cell fills it.
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        // The gaps between the cells are the lines. They are drawn on the surface, so they
        // come out as light as the lines of a list group.
        .background(DSColor.separator)
        .background(DSColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    private func rows(for count: Int) -> [[Int]] {
        DSStatGridLayout.rows(
            count: count,
            columns: DSStatGridLayout.columns(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        )
    }
}
