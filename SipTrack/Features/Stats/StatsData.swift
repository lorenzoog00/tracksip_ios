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
        switch self {
        case .thisWeek:
            let s = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)) ?? now
            return (s, now)
        case .lastWeek:
            let s0 = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)) ?? now
            let s1 = cal.date(byAdding: .weekOfYear, value: -1, to: s0) ?? now
            return (s1, s0)
        case .thisMonth:
            let s = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now
            return (s, now)
        case .lastMonth:
            let s0 = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now
            let s1 = cal.date(byAdding: .month, value: -1, to: s0) ?? now
            return (s1, s0)
        case .last3M:
            return (cal.date(byAdding: .month, value: -3, to: now) ?? now, now)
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
    /// Drinks per week over the last eight weeks, oldest first, labelled by the week's
    /// first day ("12/7"). A night counts in the week it started.
    static func weekly(events: [NightEvent], entries: [DrinkEntry], now: Date = Date(),
                       calendar cal: Calendar = .current) -> [StatsBar] {
        let drinks = drinksByNight(entries)
        let fmt = DateFormatter()
        fmt.dateFormat = "M/d"
        return (0..<8).map { offset in
            let ref = cal.date(byAdding: .weekOfYear, value: offset - 7, to: now) ?? now
            guard let weekStart = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: ref)),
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
        let days: [(String, Int)] = [
            ("Mon", 2), ("Tue", 3), ("Wed", 4), ("Thu", 5),
            ("Fri", 6), ("Sat", 7), ("Sun", 1),
        ]
        return days.map { label, weekday in
            let nights = events.filter {
                $0.endTime != nil && cal.component(.weekday, from: $0.startTime) == weekday
            }
            let total = nights.reduce(0) { $0 + (drinks[$1.id] ?? 0) }
            let average = nights.isEmpty ? 0.0 : Double(total) / Double(nights.count)
            return StatsBar(id: label, label: label, value: average, nights: nights.count)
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

    /// Each night's drinks, as `AppState.totalDrinks(for:)` counts them.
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
        var rows = [
            CompareRow(id: "nights", label: "Nights", a: "\(a.totalEvents)", b: "\(b.totalEvents)",
                       change: StatsFormat.change(Double(b.totalEvents - a.totalEvents))),
            CompareRow(id: "drinks", label: "Total drinks", a: "\(a.totalDrinks)", b: "\(b.totalDrinks)",
                       change: StatsFormat.change(Double(b.totalDrinks - a.totalDrinks))),
            CompareRow(id: "average", label: "Drinks per night",
                       a: StatsFormat.perNight(a), b: StatsFormat.perNight(b),
                       change: StatsFormat.change(b.avgDrinksPerNight - a.avgDrinksPerNight)),
        ]
        if showsCalories {
            rows.append(CompareRow(id: "calories", label: "Calories",
                                   a: "\(Int(a.totalCalories))", b: "\(Int(b.totalCalories))",
                                   change: StatsFormat.change(b.totalCalories - a.totalCalories)))
        }
        rows.append(CompareRow(id: "alcohol", label: "Alcohol",
                               a: "\(Int(a.totalAlcoholG))g", b: "\(Int(b.totalAlcoholG))g",
                               change: StatsFormat.change(b.totalAlcoholG - a.totalAlcoholG)))
        rows.append(CompareRow(id: "bac", label: "Avg mean BAC",
                               a: a.avgMeanBAC > 0 ? StatsFormat.bac(a.avgMeanBAC) : "—",
                               b: b.avgMeanBAC > 0 ? StatsFormat.bac(b.avgMeanBAC) : "—",
                               change: StatsFormat.change(b.avgMeanBAC - a.avgMeanBAC)))
        return rows
    }

    /// The weekday bars of both periods, Monday first.
    static func weekdays(_ stats: PeriodStats) -> [StatsBar] {
        ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].map {
            StatsBar(id: $0, label: $0, value: stats.dayOfWeekAvg[$0] ?? 0, nights: 0)
        }
    }
}

/// How Stats writes its numbers.
enum StatsFormat {
    /// "0.082%".
    static func bac(_ value: Double) -> String {
        String(format: "%.3f%%", value)
    }

    /// "5.6".
    static func decimal(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    /// A period's drinks per night, or a dash when it has no nights.
    static func perNight(_ stats: PeriodStats) -> String {
        stats.totalEvents == 0 ? "—" : decimal(stats.avgDrinksPerNight)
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
        "across \(nights) night\(nights == 1 ? "" : "s")"
    }

    /// "Impaired · across 46 nights": the average's stage and what it covers.
    static func averageDetail(bac: Double, nights: Int) -> String {
        "\(IntoxicationStage.stage(for: bac).name) · \(across(nights: nights))"
    }

    /// "Friday" for "Fri".
    static func dayName(_ short: String) -> String {
        let names = ["Mon": "Monday", "Tue": "Tuesday", "Wed": "Wednesday", "Thu": "Thursday",
                     "Fri": "Friday", "Sat": "Saturday", "Sun": "Sunday"]
        return names[short] ?? short
    }

    /// "9 drinks".
    static func drinks(_ count: Int) -> String {
        "\(count) drink\(count == 1 ? "" : "s")"
    }

    /// How B differs from A: "↓ 3", "↑ 1.5", or "=" under a twentieth.
    static func change(_ delta: Double) -> String {
        guard abs(delta) >= 0.05 else { return "=" }
        let size = abs(delta)
        let arrow = delta < 0 ? "↓" : "↑"
        if size == Double(Int(size)) { return "\(arrow) \(Int(size))" }
        return "\(arrow) \(String(format: "%.1f", size))"
    }

    /// The line under Compare's number: "18% lighter than Last Month", "Same pace both
    /// periods", or that there is nothing yet.
    static func comparison(a: PeriodStats, b: PeriodStats) -> String {
        guard a.totalEvents > 0 || b.totalEvents > 0 else { return "No data yet — start tracking!" }
        let delta = b.avgDrinksPerNight - a.avgDrinksPerNight
        if abs(delta) < 0.05 { return "Same pace both periods" }
        let pct = a.avgDrinksPerNight > 0 ? abs(delta) / a.avgDrinksPerNight * 100 : 0
        let direction = delta < 0 ? "lighter" : "heavier"
        return String(format: "%.0f%% %@ than %@ (%@)", pct, direction, a.label, perNight(a))
    }

    /// The arrow beside that line, or nothing when the periods match or are empty.
    static func comparisonSymbol(a: PeriodStats, b: PeriodStats) -> String? {
        guard a.totalEvents > 0 || b.totalEvents > 0 else { return nil }
        let delta = b.avgDrinksPerNight - a.avgDrinksPerNight
        guard abs(delta) >= 0.05 else { return "equal" }
        return delta < 0 ? "arrow.down" : "arrow.up"
    }
}
