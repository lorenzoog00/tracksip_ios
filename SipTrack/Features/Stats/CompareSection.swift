import Charts
import SwiftUI

/// Two periods side by side. B, the one the number is about, is white; A, the one it is
/// measured against, is grey. A change is not coloured: the app states it and does not
/// judge it.
struct CompareSection: View {
    let a: PeriodStats
    let b: PeriodStats
    @Binding var periodA: ComparePeriod
    @Binding var periodB: ComparePeriod
    let showsCalories: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            pickers
                .padding(.bottom, DSSpacing.m)
            DSStatHero(label: "Drinks per night · \(b.label)", value: StatsFormat.perNight(b),
                       detail: comparisonLine, tone: .neutral)
            DSSectionLabel("Breakdown")
            CompareTableView(rows: CompareTable.rows(a: a, b: b, showsCalories: showsCalories))
            if a.totalEvents > 0 || b.totalEvents > 0 {
                DSSectionLabel("By day of week")
                CompareWeekdayCard(a: a, b: b)
            }
        }
    }

    private var pickers: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: DSSpacing.xs))
            : AnyLayout(HStackLayout(spacing: DSSpacing.xs))
        return layout {
            ComparePeriodPicker(slot: .a, selection: $periodA)
            ComparePeriodPicker(slot: .b, selection: $periodB)
        }
    }

    private var comparisonLine: Text {
        let words = StatsFormat.comparison(a: a, b: b)
        guard let symbol = StatsFormat.comparisonSymbol(a: a, b: b) else { return Text(words) }
        return Text("\(Image(systemName: symbol)) \(words)")
    }
}

/// Which side of the comparison a control or a number belongs to.
enum CompareSlot {
    /// The period measured against.
    case a
    /// The period the number is about.
    case b

    var letter: String {
        switch self {
        case .a: "A"
        case .b: "B"
        }
    }

    var color: Color {
        switch self {
        case .a: DSColor.textTertiary
        case .b: DSColor.textPrimary
        }
    }
}

/// The dot that marks a slot in the pickers, the table and the chart's key.
struct CompareSlotDot: View {
    let slot: CompareSlot

    var body: some View {
        Circle()
            .fill(slot.color)
            .frame(width: DSSpacing.xs, height: DSSpacing.xs)
            .accessibilityHidden(true)
    }
}

/// A menu of the periods, showing the one chosen.
struct ComparePeriodPicker: View {
    let slot: CompareSlot
    @Binding var selection: ComparePeriod

    var body: some View {
        Menu {
            Picker("Period \(slot.letter)", selection: $selection) {
                ForEach(ComparePeriod.allCases) { period in
                    Text(period.rawValue).tag(period)
                }
            }
        } label: {
            HStack(spacing: DSSpacing.xs) {
                CompareSlotDot(slot: slot)
                Text(slot.letter)
                    .dsText(.footnote, weight: .semibold)
                    .foregroundStyle(DSColor.textSecondary)
                Text(selection.rawValue)
                    .dsText(.body, weight: .semibold)
                    .foregroundStyle(DSColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .dsText(.footnote, weight: .semibold)
                    .foregroundStyle(DSColor.textTertiary)
            }
            .padding(.horizontal, DSSpacing.s)
            .padding(.vertical, DSSpacing.xs)
            .frame(maxWidth: .infinity, minHeight: DSSize.touchTarget)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        }
        .accessibilityLabel("Period \(slot.letter)")
        .accessibilityValue(selection.rawValue)
    }
}

/// Each number of both periods and how B differs. At the accessibility text sizes a row
/// puts its label over its three values.
struct CompareTableView: View {
    let rows: [CompareRow]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var valueWidth: CGFloat = 64

    var body: some View {
        DSListGroup {
            if !isStacked {
                header
            }
            ForEach(rows) { row in
                rowView(row)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.label)
                    .accessibilityValue("A \(row.a), B \(row.b), change \(row.change)")
            }
        }
    }

    private var isStacked: Bool { dynamicTypeSize.isAccessibilitySize }

    private var header: some View {
        HStack(spacing: DSSpacing.s) {
            Spacer(minLength: 0)
            headerCell(.a)
            headerCell(.b)
            Text("Change")
                .dsText(.footnote, weight: .semibold)
                .foregroundStyle(DSColor.textSecondary)
                .frame(width: valueWidth, alignment: .trailing)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .accessibilityHidden(true)
    }

    private func headerCell(_ slot: CompareSlot) -> some View {
        HStack(spacing: DSSpacing.xxs) {
            CompareSlotDot(slot: slot)
            Text(slot.letter)
                .dsText(.footnote, weight: .semibold)
                .foregroundStyle(DSColor.textSecondary)
        }
        .frame(width: valueWidth, alignment: .trailing)
    }

    @ViewBuilder
    private func rowView(_ row: CompareRow) -> some View {
        if isStacked {
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(row.label)
                    .dsText(.body)
                    .foregroundStyle(DSColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: DSSpacing.s) {
                    named(CompareSlot.a.letter) { value(row.a, slot: .a) }
                    named(CompareSlot.b.letter) { value(row.b, slot: .b) }
                    named("Change") { change(row.change) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.s)
        } else {
            HStack(spacing: DSSpacing.s) {
                Text(row.label)
                    .dsText(.body)
                    .foregroundStyle(DSColor.textPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                value(row.a, slot: .a)
                    .frame(width: valueWidth, alignment: .trailing)
                value(row.b, slot: .b)
                    .frame(width: valueWidth, alignment: .trailing)
                change(row.change)
                    .frame(width: valueWidth, alignment: .trailing)
            }
            .padding(.horizontal, DSSpacing.m)
            .frame(minHeight: DSSize.rowCompact)
        }
    }

    /// A value with what it is before it, for the stacked rows that have no header.
    private func named<Value: View>(_ name: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DSSpacing.xxs) {
            Text(name)
                .dsText(.footnote, weight: .semibold)
                .foregroundStyle(DSColor.textTertiary)
            value()
        }
    }

    private func value(_ text: String, slot: CompareSlot) -> some View {
        Text(text)
            .dsText(.body, weight: .semibold)
            .monospacedDigit()
            .foregroundStyle(slot == .b ? DSColor.textPrimary : DSColor.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private func change(_ text: String) -> some View {
        Text(text)
            .dsText(.footnote, weight: .semibold)
            .monospacedDigit()
            .foregroundStyle(DSColor.textSecondary)
            .lineLimit(1)
    }
}

/// The average drinks of a night on each weekday, A's bar beside B's.
struct CompareWeekdayCard: View {
    let a: PeriodStats
    let b: PeriodStats

    private struct Bar: Identifiable {
        let id: String
        let day: String
        let slot: String
        let value: Double
    }

    private var bars: [Bar] {
        zip(CompareTable.weekdays(a), CompareTable.weekdays(b)).flatMap { dayA, dayB in
            [Bar(id: "A-\(dayA.id)", day: dayA.label, slot: "A", value: dayA.value),
             Bar(id: "B-\(dayB.id)", day: dayB.label, slot: "B", value: dayB.value)]
        }
    }

    var body: some View {
        StatsCard {
            Text("Average drinks per night")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
            Chart(bars) { bar in
                BarMark(x: .value("Day", bar.day), y: .value("Drinks", bar.value))
                    .foregroundStyle(by: .value("Period", bar.slot))
                    .position(by: .value("Period", bar.slot))
                    .cornerRadius(DSRadius.inner / 2)
            }
            .chartForegroundStyleScale(["A": CompareSlot.a.color, "B": CompareSlot.b.color])
            .chartLegend(.hidden)
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let day = value.as(String.self) {
                            Text(day)
                                .statsAxisLabel()
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(DSColor.separator)
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(StatsFormat.decimal(number))
                                .statsAxisLabel()
                        }
                    }
                }
            }
            .frame(height: DSSize.chart)
            .accessibilityLabel("Average drinks per night by day of week, \(a.label) against \(b.label)")
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                key(.a, a.label)
                key(.b, b.label)
            }
        }
    }

    private func key(_ slot: CompareSlot, _ label: String) -> some View {
        HStack(spacing: DSSpacing.xs) {
            CompareSlotDot(slot: slot)
            Text("\(slot.letter) · \(label)")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
        }
    }
}
