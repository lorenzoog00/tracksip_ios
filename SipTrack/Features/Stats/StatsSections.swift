import Charts
import SwiftUI

/// Stats over every night: the average level, the totals, the record night, the streaks,
/// the last eight weeks, the usual week and the insights.
struct AllTimeSection: View {
    let stats: AllTimeStats
    let weeks: [StatsBar]
    let weekdays: [StatsBar]
    let showsCalories: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if stats.avgMeanBAC > 0 {
                DSStatHero(label: "Average BAC", value: StatsFormat.bac(stats.avgMeanBAC),
                           detail: Text(StatsFormat.averageDetail(bac: stats.avgMeanBAC, nights: stats.totalEvents)))
                    .padding(.bottom, DSSpacing.m)
            }
            DSStatGrid {
                DSStatCell(value: "\(stats.totalEvents)", label: "Nights")
                DSStatCell(value: "\(stats.totalDrinks)", label: "Drinks")
                DSStatCell(value: StatsFormat.decimal(stats.avgDrinksPerNight), label: "Drinks per night")
                DSStatCell(value: StatsFormat.minutes(stats.avgMinutesPerDrink), label: "Per drink")
                DSStatCell(value: StatsFormat.grams(stats.totalAlcoholG), label: "Alcohol")
                if showsCalories {
                    DSStatCell(value: StatsFormat.whole(stats.totalCalories), label: "Calories")
                } else {
                    DSStatCell(value: String(format: "%.0f", BACCalculator.standardDrinks(alcoholGrams: stats.totalAlcoholG)),
                               label: "Standard drinks")
                }
            }

            if let record = stats.recordNight {
                DSSectionLabel("Record night")
                StatsNightRow(name: record.name, date: record.date, drinks: record.total)
            }

            DSSectionLabel("Streaks")
            DSStatGrid {
                DSStatCell(value: "\(stats.weeklyStreak)", label: "Weeks in a row")
                DSStatCell(value: "\(stats.weekendStreak)", label: "Weekends in a row")
            }

            if weeks.contains(where: { $0.value > 0 }) {
                DSSectionLabel("Weekly activity")
                WeeklyActivityCard(weeks: weeks)
            }

            if weekdays.contains(where: { $0.nights > 0 }) {
                DSSectionLabel("Your typical week")
                TypicalWeekCard(days: weekdays)
            }

            if !stats.insights.isEmpty {
                DSSectionLabel("Insights")
                InsightsGroup(insights: stats.insights)
            }
        }
    }
}

/// Drinks per week over the last eight weeks, with the average of the weeks that had any.
/// The weeks over that average are drawn white.
struct WeeklyActivityCard: View {
    let weeks: [StatsBar]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Every week's date, or every other one once the text is larger than the default, so
    /// the dates never run into each other.
    private var labelledWeeks: [String] {
        guard dynamicTypeSize > .large else { return weeks.map(\.label) }
        return weeks.enumerated().filter { $0.offset % 2 == 1 }.map(\.element.label)
    }

    var body: some View {
        let average = StatsTrends.activeAverage(weeks)
        StatsCard {
            Text("Drinks per week · last 8 weeks")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
            Chart {
                if average > 0 {
                    RuleMark(y: .value("Average", average))
                        .foregroundStyle(DSColor.textTertiary)
                        .lineStyle(StrokeStyle(lineWidth: DSSize.hairline, dash: [DSSpacing.xxs, DSSpacing.xxs]))
                        .annotation(position: .top, alignment: .trailing) {
                            Text("avg")
                                .statsAxisLabel()
                        }
                }
                ForEach(weeks) { week in
                    BarMark(x: .value("Week", week.label), y: .value("Drinks", Int(week.value)))
                        .foregroundStyle(week.value == 0 ? DSColor.separator
                                         : week.value > average ? DSColor.textPrimary : DSColor.textTertiary)
                        .cornerRadius(DSRadius.inner / 2)
                }
            }
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let label = value.as(String.self), labelledWeeks.contains(label) {
                            Text(label)
                                .statsAxisLabel()
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(DSColor.separator)
                    AxisValueLabel {
                        if let count = value.as(Int.self) {
                            Text("\(count)")
                                .statsAxisLabel()
                        }
                    }
                }
            }
            .frame(height: DSSize.chart)
            .accessibilityLabel("Drinks per week over the last 8 weeks")
        }
    }
}

/// The average drinks of a night on each weekday, the busiest in white.
struct TypicalWeekCard: View {
    let days: [StatsBar]

    var body: some View {
        let top = StatsTrends.topDay(days)
        let highest = days.map(\.value).max() ?? 0
        StatsCard {
            if let top {
                Text("\(StatsFormat.dayName(top.label))s are your biggest night")
                    .dsText(.headline)
                    .foregroundStyle(DSColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            StatsBarList(
                rows: days.map { day in
                    StatsBarRow(
                        id: day.id, label: day.label,
                        fraction: highest > 0 ? day.value / highest : 0,
                        value: day.nights > 0 ? StatsFormat.decimal(day.value) : "",
                        emphasis: day.nights == 0 ? .empty : day.id == top?.id ? .top : .regular
                    )
                },
                labelWidth: DSSize.touchTarget
            )
            Text("Average drinks per night, by the day it started")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// What the numbers say, one sentence a row.
struct InsightsGroup: View {
    let insights: [String]

    var body: some View {
        DSListGroup {
            ForEach(insights, id: \.self) { insight in
                Text(insight)
                    .dsText(.body)
                    .foregroundStyle(DSColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DSSpacing.m)
                    .padding(.vertical, DSSpacing.s)
            }
        }
    }
}

/// One month: its stepper, then the average level, the totals, the best night and the
/// drinks by type; or that the month had no nights.
struct MonthlySection: View {
    let title: String
    let stats: MonthlyStats
    let canGoForward: Bool
    let showsCalories: Bool
    let onStep: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MonthStepper(title: title, canGoForward: canGoForward, onStep: onStep)
                .padding(.bottom, DSSpacing.s)
            if stats.totalEvents == 0 {
                DSEmptyState(systemImage: "moon.zzz", title: "No nights this month")
            } else {
                if stats.avgMeanBAC > 0 {
                    DSStatHero(label: "Average BAC", value: StatsFormat.bac(stats.avgMeanBAC),
                               detail: Text(StatsFormat.averageDetail(bac: stats.avgMeanBAC, nights: stats.totalEvents)))
                        .padding(.bottom, DSSpacing.m)
                }
                DSStatGrid {
                    DSStatCell(value: "\(stats.totalEvents)", label: "Nights")
                    DSStatCell(value: "\(stats.totalDrinks)", label: "Drinks")
                    DSStatCell(value: StatsFormat.decimal(stats.avgDrinksPerNight), label: "Drinks per night")
                    if showsCalories {
                        DSStatCell(value: StatsFormat.whole(stats.totalCalories), label: "Calories")
                    } else {
                        DSStatCell(value: StatsFormat.grams(stats.totalAlcoholG), label: "Alcohol")
                    }
                }
                if let record = stats.recordNight {
                    DSSectionLabel("Best night")
                    StatsNightRow(name: record.name, date: record.date, drinks: record.total)
                }
                if !stats.drinksByType.isEmpty {
                    DSSectionLabel("By type")
                    StatsCard {
                        StatsBarList(rows: Self.typeRows(stats.drinksByType), labelWidth: DSSize.typeLabel)
                    }
                }
            }
        }
    }

    /// The six most drunk types, the bar against the first.
    static func typeRows(_ types: [(name: String, count: Int)]) -> [StatsBarRow] {
        let highest = max(types.map(\.count).max() ?? 1, 1)
        return types.prefix(6).map { type in
            StatsBarRow(id: type.name, label: type.name, fraction: Double(type.count) / Double(highest),
                        value: "×\(type.count)", emphasis: .regular)
        }
    }
}
