import Foundation

enum ChallengeType: String, Codable, CaseIterable {
    case maxDrinksPerWeek    = "max_drinks_per_week"
    case maxNightsPerMonth   = "max_nights_per_month"
    case dryWeek             = "dry_week"
    case maxDrinksPerNight   = "max_drinks_per_night"
    case maxCaloriesPerWeek  = "max_calories_per_week"
    case maxMonthlyAvgBAC    = "max_monthly_avg_bac"

    /// The goals on offer, without the calorie one for people who have turned calories off.
    static func choices(showsCalories: Bool) -> [ChallengeType] {
        showsCalories ? allCases : allCases.filter { $0 != .maxCaloriesPerWeek }
    }

    var defaultTarget: Double {
        switch self {
        case .maxDrinksPerWeek:   return 10
        case .maxNightsPerMonth:  return 4
        case .dryWeek:            return 0
        case .maxDrinksPerNight:  return 4
        case .maxCaloriesPerWeek: return 1500
        case .maxMonthlyAvgBAC:   return 0.050
        }
    }

    var label: String {
        switch self {
        case .maxDrinksPerWeek:   return String(localized: "Max drinks per week")
        case .maxNightsPerMonth:  return String(localized: "Max nights per month")
        case .dryWeek:            return String(localized: "Dry week")
        case .maxDrinksPerNight:  return String(localized: "Max drinks per night")
        case .maxCaloriesPerWeek: return String(localized: "Max calories per week")
        case .maxMonthlyAvgBAC:   return String(localized: "Monthly avg BAC limit")
        }
    }
}

struct Challenge: Codable, Identifiable, Hashable {
    var id: String
    var type: ChallengeType
    var target: Double
    var startDate: Date
    var endDate: Date
    var createdAt: Date
    var completed: Bool
}
