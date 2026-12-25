import Foundation

/// One month of the Calendar as plain values: its grid, its totals and the nights of the
/// day that is open.
struct CalendarSnapshot {
    /// A day of the grid.
    struct Day: Identifiable, Equatable {
        /// The day's place in the grid.
        let id: Int
        let date: Date
        let number: String
        let isToday: Bool
        /// Whether it is the open day.
        let isSelected: Bool
        /// The highest peak of the day's nights; nil on a day without one.
        let peakBAC: Double?

        var hasNights: Bool { peakBAC != nil }
    }

    /// A finished night of the open day.
    struct Night: Identifiable, Equatable {
        let id: String
        let title: String
        /// "9 drinks · 1,180 cal".
        let detail: String
        let peakBAC: Double
        /// Whether it has a photo timeline to open.
        let hasStory: Bool
    }

    struct Stat: Identifiable, Equatable {
        let id: String
        let value: String
        let label: String
        var isAlcohol = false
    }

    /// "December 2026".
    let title: String
    /// Monday first; nil before the first day and after the last, so every row has seven.
    let cells: [Day?]
    /// Nothing when the month has no nights.
    let stats: [Stat]
    /// The open day, or nil when none of this month's is.
    let selectedDay: Date?
    let selectedNights: [Night]
}

/// What the Calendar needs to know about a night, from app state.
struct CalendarNightFacts {
    let drinks: @MainActor (String) -> Int
    let calories: @MainActor (String) -> Double
    let peakBAC: @MainActor (NightEvent) -> Double
    let hasMedia: @MainActor (String) -> Bool
}

extension CalendarSnapshot {
    /// The weekdays over the grid, Monday first, in the app's language ("L M X J V S D").
    static let weekdayLetters: [String] = { Array($0.dropFirst() + $0.prefix(1)) }(AppDates.formatter(dateStyle: .none).veryShortStandaloneWeekdaySymbols as [String])

    /// - Parameter events: The finished nights the person can see, as `visibleEvents` gives them.
    static func make(month: Date, selectedDay: Date?, events: [NightEvent], facts: CalendarNightFacts,
                     showsCalories: Bool, today: Date = Date(),
                     calendar cal: Calendar = .current) -> CalendarSnapshot {
        func inMonth(_ date: Date) -> Bool { cal.isDate(date, equalTo: month, toGranularity: .month) }
        let monthEvents = events.filter { inMonth($0.startTime) }
        let selectedDay = selectedDay.flatMap { inMonth($0) ? $0 : nil }
        let cells = grid(month: month, calendar: cal).enumerated().map { index, date -> Day? in
            guard let date else { return nil }
            let dayEvents = monthEvents.filter { cal.isDate($0.startTime, inSameDayAs: date) }
            return Day(id: index, date: date, number: "\(cal.component(.day, from: date))",
                       isToday: cal.isDate(date, inSameDayAs: today),
                       isSelected: selectedDay.map { cal.isDate($0, inSameDayAs: date) } ?? false,
                       peakBAC: dayEvents.isEmpty ? nil : dayEvents.map { facts.peakBAC($0) }.max())
        }
        let nights = selectedDay.map { day in
            events.filter { cal.isDate($0.startTime, inSameDayAs: day) }.map {
                night($0, facts: facts, showsCalories: showsCalories)
            }
        } ?? []
        return CalendarSnapshot(
            title: AppDates.formatter("MMMM yyyy").string(from: month),
            cells: cells,
            stats: stats(monthEvents, facts: facts, showsCalories: showsCalories),
            selectedDay: selectedDay,
            selectedNights: nights
        )
    }

    /// The month's days from Monday, padded with nil to whole weeks.
    static func grid(month: Date, calendar cal: Calendar = .current) -> [Date?] {
        guard let monthStart = cal.dateInterval(of: .month, for: month)?.start,
              let range = cal.range(of: .day, in: .month, for: monthStart) else { return [] }
        var leading = cal.component(.weekday, from: monthStart) - 2
        if leading < 0 { leading += 7 }
        var result: [Date?] = Array(repeating: nil, count: leading)
        for day in range {
            result.append(cal.date(byAdding: .day, value: day - 1, to: monthStart))
        }
        while result.count % 7 != 0 { result.append(nil) }
        return result
    }

    /// Nights, drinks, calories while they are shown, and the average of the peaks.
    static func stats(_ events: [NightEvent], facts: CalendarNightFacts, showsCalories: Bool) -> [Stat] {
        guard !events.isEmpty else { return [] }
        let drinks = events.reduce(0) { $0 + facts.drinks($1.id) }
        let calories = Int(events.reduce(0.0) { $0 + facts.calories($1.id) })
        var stats = [
            Stat(id: "nights", value: "\(events.count)", label: String(localized: "Nights")),
            Stat(id: "drinks", value: "\(drinks)", label: String(localized: "Drinks")),
        ]
        if showsCalories {
            stats.append(Stat(id: "calories", value: calories.formatted(), label: String(localized: "Calories")))
        }
        let peaks = events.map { facts.peakBAC($0) }.filter { $0 > 0 }
        if !peaks.isEmpty {
            let average = peaks.reduce(0, +) / Double(peaks.count)
            stats.append(Stat(id: "bac", value: BACFormat.percent(average), label: String(localized: "Average peak BAC"),
                              isAlcohol: true))
        }
        return stats
    }

    static func night(_ event: NightEvent, facts: CalendarNightFacts, showsCalories: Bool) -> Night {
        let drinks = facts.drinks(event.id)
        var detail = StatsFormat.drinks(drinks)
        if showsCalories {
            detail += " · \(Int(facts.calories(event.id)).formatted()) cal"
        }
        return Night(id: event.id, title: event.displayName, detail: detail, peakBAC: facts.peakBAC(event),
                     hasStory: event.endTime != nil && (drinks > 0 || facts.hasMedia(event.id)))
    }

    /// "Monday, Dec 15 · 1 night".
    static func dayTitle(_ date: Date, nights: Int) -> String {
        let day = AppDates.formatter("EEEE, MMM d").string(from: date)
        return nights == 0 ? day : nights == 1 ? String(localized: "\(day) · 1 night") : String(localized: "\(day) · \(nights) nights")
    }
}
