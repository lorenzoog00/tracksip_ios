import Foundation

/// A night's curve for the chart card (`NightBACChartCard`): what was, up to now, and what is
/// still ahead, with the drinks of each hour. Your own night or a friend's shared one.
struct NightBACChartData {
    struct Hour: Identifiable {
        let start: Date
        let end: Date
        let firstDrinkTime: Date
        let drinks: [Drink]

        var id: Date { start }
        var summary: String { drinks.map { "\($0.name) ×\($0.quantity)" }.joined(separator: " · ") }
    }

    struct Drink {
        let name: String
        let quantity: Int
    }

    let start: Date
    let end: Date
    let current: BACDataPoint
    let history: [BACDataPoint]
    let projection: [BACDataPoint]
    let hours: [Hour]
    let isFinished: Bool

    init(
        eventStart: Date, now: Date, currentBAC: Double, samples: [BACDataPoint],
        entries: [DrinkEntry], drinkTypes: [DrinkType], calendar: Calendar = .current,
        isFinished: Bool = false
    ) {
        let logged = entries.filter { $0.timestamp <= now }
        let start = min(eventStart, now, logged.map(\.timestamp).min() ?? now, samples.first?.date ?? now)
        let current = BACDataPoint(date: now, bac: currentBAC)
        var history = samples.filter { $0.date < now }
        if start < (history.first?.date ?? now) {
            history.insert(BACDataPoint(date: start, bac: 0), at: 0)
        }
        history.append(current)

        var projection = [current] + samples.filter { $0.date > now }
        let last = projection.last ?? current
        let oneHourAhead = now.addingTimeInterval(3600)
        if !isFinished && last.bac == 0 && last.date < oneHourAhead {
            projection.append(BACDataPoint(date: oneHourAhead, bac: 0))
        }

        self.start = start
        self.end = max(projection.last?.date ?? now, start.addingTimeInterval(1))
        self.current = current
        self.history = history
        self.projection = projection
        self.hours = Self.groupByHour(entries: logged, drinkTypes: drinkTypes, calendar: calendar)
        self.isFinished = isFinished
    }

    var yMax: Double {
        let peak = max(history.map(\.bac).max() ?? 0, projection.map(\.bac).max() ?? 0)
        let top = peak * 1.18
        // `0...yMax` traps on NaN; a bad value falls back to the minimum height.
        guard top.isFinite else { return 0.04 }
        return max(top, 0.04)
    }

    func bac(at date: Date) -> Double {
        BACCalculator.interpolatedBAC(at: date, sorted: date <= current.date ? history : projection)
    }

    func hour(containing date: Date) -> Hour? {
        hours.first { date >= $0.start && date < $0.end }
    }

    /// Hours between x-axis labels.
    ///
    /// `.automatic(desiredCount:)` is only a hint: Charts happily lands on an
    /// hourly tick for a long night, and an hour label is wide enough that
    /// eight of them overlap into mush. Deriving the stride from the span the
    /// chart actually covers caps how many labels can ever be drawn.
    static func xStrideHours(span: TimeInterval) -> Int {
        let hours = span / 3600
        switch hours {
        case ..<4: return 1
        case ..<8: return 2
        case ..<14: return 3
        default: return 4
        }
    }

    var xStrideHours: Int { Self.xStrideHours(span: end.timeIntervalSince(start)) }

    private static func groupByHour(entries: [DrinkEntry], drinkTypes: [DrinkType], calendar: Calendar) -> [Hour] {
        let byHour = Dictionary(grouping: entries) { entry in
            calendar.dateInterval(of: .hour, for: entry.timestamp)?.start ?? entry.timestamp
        }
        return byHour.compactMap { start, entries -> Hour? in
            guard let firstDrinkTime = entries.map(\.timestamp).min() else { return nil }
            let drinks = Dictionary(grouping: entries, by: \.drinkTypeId).map { id, entries in
                Drink(
                    name: drinkTypes.first { $0.id == id }?.name ?? String(localized: "Unknown drink"),
                    quantity: entries.reduce(0) { $0 + $1.quantity }
                )
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return Hour(start: start, end: start.addingTimeInterval(3600), firstDrinkTime: firstDrinkTime, drinks: drinks)
        }.sorted { $0.start < $1.start }
    }
}

extension NightBACChartData {
    /// The longest stretch a friend's chart covers, ending at its cut.
    static let maxSharedSpan: TimeInterval = 48 * 3600

    /// A friend's shared night, drawn with the same card as your own Stats. The
    /// shared curve is already computed (one sample every 5 min), so it is split at
    /// `now` into history and projection; a finished night ends at its close.
    init(shared night: SharedNight, now: Date, calendar: Calendar = .current) {
        let points = night.samples.enumerated().map { index, value in
            BACDataPoint(
                date: night.startedAt.addingTimeInterval(Double(index) * SharedNight.sampleInterval),
                bac: value
            )
        }
        let live = night.isLive(now: now)
        let cut = live ? now : (night.endedAt ?? points.last?.date ?? night.lastDrinkAt)
        let current = BACDataPoint(date: cut, bac: max(0, night.bac(at: cut)))
        // A friend's "live" night can claim to have started years ago; the x-axis
        // would then need thousands of hour marks. Show at most the 48 h before the cut.
        let chartStart = max(night.startedAt, cut.addingTimeInterval(-Self.maxSharedSpan))
        let clamped = chartStart > night.startedAt
        let shown = points.filter { $0.date >= chartStart }

        var history = shown.filter { $0.date < cut }
        if history.first.map({ $0.date > chartStart }) ?? true {
            let bac = clamped ? max(0, night.bac(at: chartStart)) : 0
            history.insert(BACDataPoint(date: chartStart, bac: bac), at: 0)
        }
        history.append(current)
        let projection = [current] + shown.filter { $0.date > cut }

        self.start = min(chartStart, cut)
        self.end = max(projection.last?.date ?? cut, start.addingTimeInterval(1))
        self.current = current
        self.history = history
        self.projection = projection
        self.hours = Self.groupByHour(
            shared: night.drinks.filter { $0.at <= cut && $0.at >= chartStart }, calendar: calendar
        )
        self.isFinished = !live
    }

    private static func groupByHour(shared drinks: [SharedDrink], calendar: Calendar) -> [Hour] {
        let byHour = Dictionary(grouping: drinks) { drink in
            calendar.dateInterval(of: .hour, for: drink.at)?.start ?? drink.at
        }
        return byHour.compactMap { start, drinks -> Hour? in
            guard let first = drinks.map(\.at).min() else { return nil }
            let grouped = Dictionary(grouping: drinks, by: \.name).map { name, same in
                Drink(name: name, quantity: same.count)
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return Hour(start: start, end: start.addingTimeInterval(3600), firstDrinkTime: first, drinks: grouped)
        }.sorted { $0.start < $1.start }
    }
}
