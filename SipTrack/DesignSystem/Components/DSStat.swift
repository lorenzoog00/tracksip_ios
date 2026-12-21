import SwiftUI

/// What a number is about, which is the only thing that colours it.
nonisolated enum DSStatTone: Equatable {
    case neutral
    /// An alcohol level: the one use of amber for a number.
    case alcohol
    /// This BAC, in the colour of its stage, as everywhere else a BAC is shown.
    case bac(Double)
    case water

    var color: Color {
        switch self {
        case .neutral: DSColor.textPrimary
        case .alcohol: DSColor.accent
        case .bac(let value): IntoxicationStage.stage(for: value).color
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
                .dsText(.footnote, weight: .medium, color: DSColor.textSecondary)
            Text(value)
                .dsText(.display)
                .monospacedDigit()
                .foregroundStyle(tone.color)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let detail {
                detail
                    .dsText(.footnote, color: DSColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DSSpacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

/// One number of a `DSStatGrid`, with what it is under it, and an optional line that puts
/// it in context ("Usual 1.1").
struct DSStatCell: View {
    private let value: String
    private let label: String
    private let detail: String?
    private let tone: DSStatTone

    init(value: String, label: String, detail: String? = nil, tone: DSStatTone = .neutral) {
        self.value = value
        self.label = label
        self.detail = detail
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
                .dsText(.footnote, color: DSColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail)
                    .dsText(.footnote, weight: .medium)
                    .monospacedDigit()
                    .foregroundStyle(DSColor.textSecondary)
                    .padding(.top, DSSpacing.xxs)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(detail.map { "\(value), \($0)" } ?? value)
    }
}

/// A number read in one line with its word, the way it is said: "Drink 4", "Out 2:04",
/// "0.05 BAC". The word is grey, the number in its tone; for a row of small facts under
/// something else, where a `DSStatCell` would be too big.
struct DSStatInline: View {
    /// Which comes first when it is read.
    enum Order {
        case labelFirst
        case valueFirst
    }

    private let value: String
    private let label: String
    private let order: Order
    private let tone: DSStatTone

    init(_ label: String, value: String, order: Order = .labelFirst, tone: DSStatTone = .neutral) {
        self.value = value
        self.label = label
        self.order = order
        self.tone = tone
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DSSpacing.xxs) {
            if order == .labelFirst { word }
            Text(value)
                .dsText(.headline)
                .monospacedDigit()
                .foregroundStyle(tone.color)
            if order == .valueFirst { word }
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private var word: some View {
        Text(label)
            .dsText(.footnote)
            .foregroundStyle(DSColor.textSecondary)
    }
}

/// How the cells of a `DSStatGrid` fall into rows.
nonisolated enum DSStatGridLayout {
    /// Two cells to a row; one at the accessibility text sizes, where two no longer fit.
    static func columns(isAccessibilitySize: Bool) -> Int {
        isAccessibilitySize ? 1 : 2
    }

    /// The cells' positions row by row. A last row that is short keeps only its cells, which
    /// share its width, so the grid never draws an empty cell.
    static func rows(count: Int, columns: Int) -> [[Int]] {
        guard count > 0, columns > 0 else { return [] }
        return stride(from: 0, to: count, by: columns).map { start in
            Array(start..<min(start + columns, count))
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
                            cells[position]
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
