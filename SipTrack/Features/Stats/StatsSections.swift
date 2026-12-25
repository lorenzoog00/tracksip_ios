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
            StatsAverageHero(bac: stats.avgMeanBAC, nights: stats.totalEvents)
            DSStatGrid {
                DSStatCell(value: "\(stats.totalEvents)", label: String(localized: "Nights"))
                DSStatCell(value: "\(stats.totalDrinks)", label: String(localized: "Drinks"))
                DSStatCell(value: NightFormat.decimal(stats.avgDrinksPerNight), label: String(localized: "Drinks per night"))
                DSStatCell(value: StatsFormat.minutes(stats.avgMinutesPerDrink), label: String(localized: "Per drink"))
                DSStatCell(value: StatsFormat.grams(stats.totalAlcoholG), label: String(localized: "Alcohol"))
                if showsCalories {
                    DSStatCell(value: StatsFormat.whole(stats.totalCalories), label: String(localized: "Calories"))
                } else {
                    DSStatCell(value: String(format: "%.0f", BACCalculator.standardDrinks(alcoholGrams: stats.totalAlcoholG)),
                               label: String(localized: "Standard drinks"))
                }
            }

            if let record = stats.recordNight {
                DSSectionLabel(String(localized: "Record night"))
                StatsNightRow(name: record.name, date: record.date, drinks: record.total)
            }

            DSSectionLabel(String(localized: "Streaks"))
            DSStatGrid {
                DSStatCell(value: "\(stats.weeklyStreak)", label: String(localized: "Weeks in a row"))
                DSStatCell(value: "\(stats.weekendStreak)", label: String(localized: "Weekends in a row"))
            }

            if weeks.contains(where: { $0.value > 0 }) {
                DSSectionLabel(String(localized: "Weekly activity"))
                WeeklyActivityCard(weeks: weeks)
            }

            if weekdays.contains(where: { $0.nights > 0 }) {
                DSSectionLabel(String(localized: "Your typical week"))
                TypicalWeekCard(days: weekdays)
            }

            if !stats.insights.isEmpty {
                DSSectionLabel(String(localized: "Insights"))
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
        let labelled = Set(labelledWeeks)
        StatsCard {
            Text("Drinks per week · last 8 weeks")
                .statsCaption()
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
            .statsChartAxes(showsCategory: { labelled.contains($0) }) { $0.as(Int.self).map { "\($0)" } }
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
                        value: day.nights > 0 ? NightFormat.decimal(day.value) : "",
                        emphasis: day.nights == 0 ? .empty : day.id == top?.id ? .top : .regular
                    )
                },
                labelWidth: DSSize.touchTarget
            )
            Text("Average drinks per night, by the day it started")
                .statsCaption()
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
                DSEmptyState(systemImage: "moon.zzz", title: String(localized: "No nights this month"))
            } else {
                StatsAverageHero(bac: stats.avgMeanBAC, nights: stats.totalEvents)
                DSStatGrid {
                    DSStatCell(value: "\(stats.totalEvents)", label: String(localized: "Nights"))
                    DSStatCell(value: "\(stats.totalDrinks)", label: String(localized: "Drinks"))
                    DSStatCell(value: NightFormat.decimal(stats.avgDrinksPerNight), label: String(localized: "Drinks per night"))
                    if showsCalories {
                        DSStatCell(value: StatsFormat.whole(stats.totalCalories), label: String(localized: "Calories"))
                    } else {
                        DSStatCell(value: StatsFormat.grams(stats.totalAlcoholG), label: String(localized: "Alcohol"))
                    }
                }
                .contentTransition(.numericText())
                if let record = stats.recordNight {
                    DSSectionLabel(String(localized: "Record night"))
                    StatsNightRow(name: record.name, date: record.date, drinks: record.total)
                }
                if !stats.drinksByType.isEmpty {
                    DSSectionLabel(String(localized: "By type"))
                    StatsCard {
                        StatsBarList(rows: Self.typeRows(stats.drinksByType), labelWidth: DSSize.typeLabel)
                    }
                }
            }
        }
        .contentTransition(.opacity)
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
