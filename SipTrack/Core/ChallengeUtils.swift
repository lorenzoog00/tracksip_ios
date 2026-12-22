import Foundation

enum ChallengeStatus { case active, completed, failed, expired }

struct ChallengeProgress {
    let challenge: Challenge
    let current: Double
    let target: Double
    let percentage: Double
    let isOver: Bool
    let daysLeft: Int
    let status: ChallengeStatus
    let label: String
}

struct ChallengeUtils {

    static func progress(
        challenge: Challenge,
        events: [NightEvent],
        entries: [DrinkEntry],
        foods: [FoodEntry],
        drinkTypes: [DrinkType],
        profile: UserProfile
    ) -> ChallengeProgress {
        let now = Date()
        let week = weekBounds(for: challenge.startDate)
        let weekIds = Set(events.filter { $0.startTime >= week.start && $0.startTime <= week.end }.map(\.id))
        let weekEntries = entries.filter { weekIds.contains($0.eventId) }
        let inPeriod = events.filter { $0.startTime >= challenge.startDate && $0.startTime <= challenge.endDate }
        let ended = inPeriod.filter { $0.endTime != nil }
        let current: Double = switch challenge.type {
        case .maxDrinksPerWeek, .dryWeek:
            Double(weekEntries.reduce(0) { $0 + $1.quantity })
        case .maxNightsPerMonth:
            Double(ended.count)
        case .maxDrinksPerNight:
            Double(inPeriod.map { night in entries.filter { $0.eventId == night.id }.reduce(0) { $0 + $1.quantity } }
                .max() ?? 0)
        case .maxCaloriesPerWeek:
            NightStats.totalCalories(weekEntries, drinkTypes: drinkTypes)
        case .maxMonthlyAvgBAC:
            AnalyticsEngine.computeAvgMeanBAC(ended.map { NightLog($0, from: entries, food: foods) },
                                              drinkTypes: drinkTypes, profile: profile)
        }
        let pct = challenge.target > 0 ? min(current / challenge.target, 2.0) : (current > 0 ? 1.0 : 0.0)
        let isOver = current > challenge.target
        let daysLeft = max(0, Calendar.current.dateComponents([.day], from: now, to: challenge.endDate).day ?? 0)

        let status: ChallengeStatus
        if now > challenge.endDate {
            status = isOver ? .failed : .completed
        } else if challenge.completed {
            status = .completed
        } else {
            status = .active
        }

        let label: String
        switch challenge.type {
        case .dryWeek:
            label = current == 0 ? "No drinks this week" : "\(Int(current)) drink\(current > 1 ? "s" : "") so far"
        case .maxMonthlyAvgBAC:
            label = current == 0
                ? "No events tracked yet"
                : "avg \(BACFormat.percent(current)) / target \(BACFormat.percent(challenge.target))"
        default:
            label = "\(Int(current)) / \(Int(challenge.target)) \(challenge.type.label)"
        }

        return ChallengeProgress(
            challenge: challenge,
            current: current,
            target: challenge.target,
            percentage: pct,
            isOver: isOver,
            daysLeft: daysLeft,
            status: status,
            label: label
        )
    }

    static func weekBounds(for date: Date) -> (start: Date, end: Date) {
        var cal = Calendar.current
        cal.firstWeekday = 2
        let start = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)) ?? date
        let end = cal.date(byAdding: .day, value: 6, to: start) ?? start
        return (start, end)
    }

    static func monthBounds(for date: Date) -> (start: Date, end: Date) {
        let cal = Calendar.current
        let start = cal.date(from: cal.dateComponents([.year, .month], from: date)) ?? date
        let end = cal.date(byAdding: DateComponents(month: 1, day: -1), to: start) ?? start
        return (start, end)
    }

    static func defaultEndDate(for type: ChallengeType, from start: Date = Date()) -> Date {
        switch type {
        case .maxDrinksPerWeek, .dryWeek, .maxDrinksPerNight:
            return weekBounds(for: start).end
        case .maxNightsPerMonth, .maxCaloriesPerWeek, .maxMonthlyAvgBAC:
            return monthBounds(for: start).end
        }
    }
}
