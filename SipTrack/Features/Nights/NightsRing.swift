import Foundation

/// How far back the Nights ring looks.
nonisolated enum RingPeriod: String, CaseIterable {
    case week, twoWeeks, month, custom

    var title: String {
        switch self {
        case .week: "Week"
        case .twoWeeks: "2 weeks"
        case .month: "Month"
        case .custom: "Custom"
        }
    }

    /// The first and last day counted, both at midnight. The fixed periods end today; a
    /// custom range takes its two days in either order.
    func days(today: Date, customFrom: Date, customTo: Date, calendar: Calendar) -> (from: Date, to: Date) {
        let end = calendar.startOfDay(for: today)
        func back(_ count: Int) -> Date { calendar.date(byAdding: .day, value: -count, to: end) ?? end }
        switch self {
        case .week: return (back(6), end)
        case .twoWeeks: return (back(13), end)
        case .month: return (back(29), end)
        case .custom:
            let a = calendar.startOfDay(for: customFrom)
            let b = calendar.startOfDay(for: customTo)
            return (min(a, b), max(a, b))
        }
    }

    /// The next or previous period, stopping at the ends.
    func stepped(by offset: Int) -> RingPeriod {
        let all = RingPeriod.allCases
        let index = (all.firstIndex(of: self) ?? 0) + offset
        return all[min(all.count - 1, max(0, index))]
    }
}

/// One night's numbers, for the ring.
nonisolated struct NightNumbers: Equatable {
    var drinks = 0
    var calories = 0.0
    var peakBAC = 0.0
}

/// What the Nights ring counts over its period.
nonisolated enum RingMetric: String, CaseIterable {
    case drinks, peakBAC, calories, nights

    /// The menu's choices, without calories for people who have turned them off.
    static func choices(showsCalories: Bool) -> [RingMetric] {
        showsCalories ? allCases : allCases.filter { $0 != .calories }
    }

    /// The stored choice, or drinks when there is none or it is now hidden.
    static func chosen(_ stored: String, showsCalories: Bool) -> RingMetric {
        guard let metric = RingMetric(rawValue: stored),
              choices(showsCalories: showsCalories).contains(metric) else { return .drinks }
        return metric
    }

    /// In the menu.
    var title: String {
        switch self {
        case .drinks: "Drinks"
        case .peakBAC: "Average peak BAC"
        case .calories: "Calories"
        case .nights: "Nights out"
        }
    }

    var icon: String {
        switch self {
        case .drinks: "wineglass.fill"
        case .peakBAC: "gauge.with.needle"
        case .calories: "flame.fill"
        case .nights: "moon.stars.fill"
        }
    }

    /// Over the period's nights. The average peak leaves out nights with no drink.
    func value(of nights: [NightNumbers]) -> Double {
        switch self {
        case .drinks: return Double(nights.reduce(0) { $0 + $1.drinks })
        case .calories: return nights.reduce(0.0) { $0 + $1.calories }
        case .nights: return Double(nights.count)
        case .peakBAC:
            let peaks = nights.map(\.peakBAC).filter { $0 > 0 }
            return peaks.isEmpty ? 0 : peaks.reduce(0, +) / Double(peaks.count)
        }
    }

    /// The number in the middle.
    func formatted(_ value: Double) -> String {
        switch self {
        case .peakBAC: BACFormat.text(value)
        case .calories: Int(value.rounded()).formatted()
        case .drinks, .nights: "\(Int(value))"
        }
    }

    /// Under the number: what it counts.
    func unit(_ value: Double) -> String {
        let one = Int(value) == 1
        switch self {
        case .drinks: return one ? "drink" : "drinks"
        case .peakBAC: return "avg peak BAC"
        case .calories: return "calories"
        case .nights: return one ? "night out" : "nights out"
        }
    }

    /// The line under that.
    func detail(nights: Int, days: Int) -> String {
        switch self {
        case .nights: "in \(days) days"
        default: nights == 1 ? "1 night" : "\(nights) nights"
        }
    }
}

/// What the night cards show.
nonisolated enum NightCardMode: String, CaseIterable {
    case photos, stats

    var title: String {
        switch self {
        case .photos: "Photos"
        case .stats: "Stats"
        }
    }
}

extension RingPeriod {
    /// The nights the ring counts over `range`: each that started on one of its days. The
    /// caller passes the running night with the ended ones, so a night in progress counts.
    static func nights(_ nights: [NightEvent], in range: (from: Date, to: Date), calendar: Calendar) -> [NightEvent] {
        nights.filter {
            let day = calendar.startOfDay(for: $0.startTime)
            return day >= range.from && day <= range.to
        }
    }
}
