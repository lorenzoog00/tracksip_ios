import Foundation

/// The two stretches of time Compare sets side by side.
enum ComparePeriod: String, CaseIterable, Identifiable {
    case thisWeek  = "This Week"
    case lastWeek  = "Last Week"
    case thisMonth = "This Month"
    case lastMonth = "Last Month"
    case last3M    = "Last 3 Months"

    var id: String { rawValue }

    func dateRange(now: Date = Date(), calendar cal: Calendar = .current) -> (from: Date, to: Date) {
        let week = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let month = cal.dateInterval(of: .month, for: now)?.start ?? now
        switch self {
        case .thisWeek: return (week, now)
        case .lastWeek: return (cal.date(byAdding: .weekOfYear, value: -1, to: week) ?? now, week)
        case .thisMonth: return (month, now)
        case .lastMonth: return (cal.date(byAdding: .month, value: -1, to: month) ?? now, month)
        case .last3M: return (cal.date(byAdding: .month, value: -3, to: now) ?? now, now)
        }
    }
}

/// One bar of a chart: a week's drinks, or a weekday's average.
struct StatsBar: Identifiable, Equatable {
    let id: String
    let label: String
    let value: Double
    /// Nights behind the value; a bar with none is drawn empty.
    let nights: Int
}

/// The charts of All time, worked out from the finished nights.
enum StatsTrends {
    /// The days of the week, Monday first: short name, full name and `Calendar` weekday.
    static let weekdays: [(short: String, name: String, number: Int)] = [
        ("Mon", String(localized: "Monday"), 2), ("Tue", String(localized: "Tuesday"), 3), ("Wed", String(localized: "Wednesday"), 4), ("Thu", String(localized: "Thursday"), 5),
        ("Fri", String(localized: "Friday"), 6), ("Sat", String(localized: "Saturday"), 7), ("Sun", String(localized: "Sunday"), 1),
    ]

    /// Drinks per week over the last eight weeks, oldest first, labelled by the week's
    /// first day ("12/7"). A night counts in the week it started.
    static func weekly(events: [NightEvent], entries: [DrinkEntry], now: Date = Date(),
                       calendar cal: Calendar = .current) -> [StatsBar] {
        let drinks = drinksByNight(entries)
        let fmt = AppDates.formatter("M/d")
        return (0..<8).map { offset in
            let ref = cal.date(byAdding: .weekOfYear, value: offset - 7, to: now) ?? now
            guard let weekStart = cal.dateInterval(of: .weekOfYear, for: ref)?.start,
                  let weekEnd = cal.date(byAdding: .day, value: 6, to: weekStart) else {
                return StatsBar(id: "week-\(offset)", label: "", value: 0, nights: 0)
            }
            let nights = events.filter {
                $0.endTime != nil && $0.startTime >= weekStart && $0.startTime <= weekEnd
            }
            let total = nights.reduce(0) { $0 + (drinks[$1.id] ?? 0) }
            return StatsBar(id: "week-\(offset)", label: fmt.string(from: weekStart),
                            value: Double(total), nights: nights.count)
        }
    }

    /// The average drinks of a night that started on each weekday, Monday first.
    static func dayOfWeek(events: [NightEvent], entries: [DrinkEntry],
                          calendar cal: Calendar = .current) -> [StatsBar] {
        let drinks = drinksByNight(entries)
        return weekdays.map { day in
            let nights = events.filter {
                $0.endTime != nil && cal.component(.weekday, from: $0.startTime) == day.number
            }
            let total = nights.reduce(0) { $0 + (drinks[$1.id] ?? 0) }
            let average = nights.isEmpty ? 0.0 : Double(total) / Double(nights.count)
            return StatsBar(id: day.short, label: AppDates.formatter(dateStyle: .none).shortStandaloneWeekdaySymbols[day.number - 1], value: average, nights: nights.count)
        }
    }

    /// The average of the weeks that had drinks, the dashed line over the weekly bars.
    static func activeAverage(_ weeks: [StatsBar]) -> Double {
        let active = weeks.filter { $0.value > 0 }
        guard !active.isEmpty else { return 0 }
        return active.reduce(0) { $0 + $1.value } / Double(active.count)
    }

    /// The weekday with the highest average; the first of equals.
    static func topDay(_ days: [StatsBar]) -> StatsBar? {
        days.max(by: { $0.value < $1.value })
    }

    /// Each night's drinks, as `NightStore.totalDrinks(for:)` counts them.
    static func drinksByNight(_ entries: [DrinkEntry]) -> [String: Int] {
        entries.reduce(into: [:]) { $0[$1.eventId, default: 0] += $1.quantity }
    }
}

/// One line of Compare's table: a number for A, for B, and how B differs.
struct CompareRow: Identifiable, Equatable {
    let id: String
    let label: String
    let a: String
    let b: String
    let change: String
}

enum CompareTable {
    static func rows(a: PeriodStats, b: PeriodStats, showsCalories: Bool) -> [CompareRow] {
        /// A line: how a period's number is written, and the number B's change is taken from.
        /// The change is written the way the row's numbers are, so it never shows more or fewer
        /// places than they do.
        func row(_ id: String, _ label: String, _ text: (PeriodStats) -> String,
                 _ number: (PeriodStats) -> Double, change written: StatsFormat.Change = .decimal) -> CompareRow {
            CompareRow(id: id, label: label, a: text(a), b: text(b),
                       change: StatsFormat.change(number(b) - number(a), written))
        }
        let rows: [CompareRow?] = [
            row("nights", String(localized: "Nights"), { "\($0.totalEvents)" }, { Double($0.totalEvents) }),
            row("drinks", String(localized: "Total drinks"), { "\($0.totalDrinks)" }, { Double($0.totalDrinks) }),
            row("average", String(localized: "Drinks per night"), { StatsFormat.perNight($0) }, { $0.avgDrinksPerNight }),
            showsCalories ? row("calories", String(localized: "Calories"), { StatsFormat.whole($0.totalCalories) }, { $0.totalCalories },
                                change: .whole) : nil,
            row("alcohol", String(localized: "Alcohol"), { StatsFormat.grams($0.totalAlcoholG) }, { $0.totalAlcoholG }, change: .grams),
            row("bac", String(localized: "Avg mean BAC"), { $0.avgMeanBAC > 0 ? BACFormat.percent($0.avgMeanBAC) : "—" }, { $0.avgMeanBAC },
                change: .bac),
        ]
        return rows.compactMap { $0 }
    }

    /// The weekday bars of a period, Monday first.
    static func weekdays(_ stats: PeriodStats) -> [StatsBar] {
        StatsTrends.weekdays.map {
            StatsBar(id: $0.short, label: AppDates.formatter(dateStyle: .none).shortStandaloneWeekdaySymbols[$0.number - 1], value: stats.dayOfWeekAvg[$0.short] ?? 0, nights: 0)
        }
    }
}

/// How Stats writes its numbers.
enum StatsFormat {
    /// A period's drinks per night, or a dash when it has no nights.
    static func perNight(_ stats: PeriodStats) -> String {
        stats.totalEvents == 0 ? "—" : NightFormat.decimal(stats.avgDrinksPerNight)
    }

    /// "46,613": whole, with the thousands marked.
    static func whole(_ value: Double) -> String {
        Int(value).formatted()
    }

    /// "5,503 g".
    static func grams(_ value: Double) -> String {
        "\(whole(value)) g"
    }

    /// "46 min".
    static func minutes(_ value: Double) -> String {
        "\(Int(value)) min"
    }

    /// "across 46 nights".
    static func across(nights: Int) -> String {
        nights == 1 ? String(localized: "across 1 night") : String(localized: "across \(nights) nights")
    }

    /// "Impaired · across 46 nights": the average's stage and what it covers.
    static func averageDetail(bac: Double, nights: Int) -> String {
        "\(IntoxicationStage.stage(for: bac).name) · \(across(nights: nights))"
    }

    /// "Friday" for "Fri".
    static func dayName(_ short: String) -> String {
        StatsTrends.weekdays.first { $0.short == short }?.name ?? short
    }

    /// "9 drinks".
    static func drinks(_ count: Int) -> String {
        count == 1 ? String(localized: "1 drink") : String(localized: "\(count) drinks")
    }

    /// How a change is written: like the numbers of its row.
    enum Change {
        /// "↓ 3", "↑ 1.5": counts and drinks per night.
        case decimal
        /// "↓ 21,024": calories.
        case whole
        /// "↓ 2,788 g": alcohol.
        case grams
        /// "↓ 0.048": a BAC, without the "%" its row's numbers carry, so it fits the column.
        case bac

        /// The smallest change that is not written "=": what the row's format would round away.
        var smallest: Double {
            switch self {
            case .decimal: 0.05
            case .whole, .grams: 0.5
            case .bac: 0.0005
            }
        }

        func text(_ size: Double) -> String {
            switch self {
            case .decimal: size == size.rounded() ? "\(Int(size))" : NightFormat.decimal(size)
            case .whole: StatsFormat.whole(size.rounded())
            case .grams: StatsFormat.grams(size.rounded())
            case .bac: BACFormat.text(size)
            }
        }
    }

    /// How B differs from A: "↓ 3", "↑ 1.5", "↓ 0.048", or "=" when the row's format would
    /// round it away.
    static func change(_ delta: Double, _ written: Change = .decimal) -> String {
        guard abs(delta) >= written.smallest else { return "=" }
        return "\(delta < 0 ? "↓" : "↑") \(written.text(abs(delta)))"
    }

    /// The line under Compare's number: "18% lighter than Last Month", "Same pace both
    /// periods", or that there is nothing yet.
    static func comparison(a: PeriodStats, b: PeriodStats) -> String {
        guard a.totalEvents > 0 || b.totalEvents > 0 else { return String(localized: "No data yet — start tracking!") }
        let delta = b.avgDrinksPerNight - a.avgDrinksPerNight
        if abs(delta) < 0.05 { return String(localized: "Same pace both periods") }
        let pct = a.avgDrinksPerNight > 0 ? abs(delta) / a.avgDrinksPerNight * 100 : 0
        let direction = delta < 0 ? String(localized: "lighter") : String(localized: "heavier")
        return String(format: String(localized: "%.0f%% %@ than %@ (%@)"), pct, direction, a.label, perNight(a))
    }

    /// The arrow beside that line, or nothing when the periods match or are empty.
    static func comparisonSymbol(a: PeriodStats, b: PeriodStats) -> String? {
        guard a.totalEvents > 0 || b.totalEvents > 0 else { return nil }
        let delta = b.avgDrinksPerNight - a.avgDrinksPerNight
        guard abs(delta) >= 0.05 else { return "equal" }
        return delta < 0 ? "arrow.down" : "arrow.up"
    }
}
