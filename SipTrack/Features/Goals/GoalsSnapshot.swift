import Foundation

/// One goal as the Goals screen shows it.
struct GoalRow: Identifiable, Equatable {
    enum Tone: Equatable {
        case active, met, missed, expired
    }

    let id: String
    let icon: String
    /// "Max drinks per week"
    let title: String
    /// "6 / 10 Max drinks per week", as `ChallengeUtils` words it.
    let detail: String
    /// "5 days left", "Completed", "Failed", "Expired".
    let status: String
    /// "60%", only while the goal runs.
    let percent: String?
    let tone: Tone
    /// How full the bar is, from 0 to 1.
    let fraction: Double
    /// Past the target: the bar is red.
    let isOver: Bool
}

extension GoalRow {
    init(_ progress: ChallengeProgress) {
        let tone: Tone = switch progress.status {
        case .active: .active
        case .completed: .met
        case .failed: .missed
        case .expired: .expired
        }
        self.init(
            id: progress.challenge.id,
            icon: GoalFormat.icon(progress.challenge.type),
            title: progress.challenge.type.label,
            detail: progress.label,
            status: GoalFormat.status(progress.status, daysLeft: progress.daysLeft),
            percent: progress.status == .active ? "\(Int(progress.percentage * 100))%" : nil,
            tone: tone,
            fraction: min(max(progress.percentage, 0), 1),
            isOver: progress.percentage > 1
        )
    }
}

/// A goal the empty screen suggests; tapped, it opens New Goal with its kind and target.
struct GoalSuggestion: Identifiable, Equatable {
    var id: String { title }
    let icon: String
    let title: String
    let detail: String
    let type: ChallengeType
    let target: Double
}

/// How Goals words and bounds each kind of goal.
enum GoalFormat {
    static func icon(_ type: ChallengeType) -> String {
        switch type {
        case .maxDrinksPerWeek: "wineglass.fill"
        case .maxNightsPerMonth: "calendar"
        case .dryWeek: "nosign"
        case .maxDrinksPerNight: "moon.fill"
        case .maxCaloriesPerWeek: "flame.fill"
        case .maxMonthlyAvgBAC: "waveform.path.ecg"
        }
    }

    /// "5 days left", "1 day left", "Ends today"; how a finished goal went.
    static func status(_ status: ChallengeStatus, daysLeft: Int) -> String {
        switch status {
        case .active:
            switch daysLeft {
            case ...0: String(localized: "Ends today")
            case 1: String(localized: "1 day left")
            default: String(localized: "\(daysLeft) days left")
            }
        case .completed: String(localized: "Completed")
        case .failed: String(localized: "Failed")
        case .expired: String(localized: "Expired")
        }
    }

    static func description(_ type: ChallengeType, target: Double) -> String {
        switch type {
        case .maxDrinksPerWeek: String(localized: "Stay under \(Int(target)) drinks total across the week.")
        case .maxNightsPerMonth: String(localized: "Go out \(Int(target)) times or fewer this month.")
        case .dryWeek: String(localized: "Zero alcohol for 7 days. A reset for body and mind.")
        case .maxDrinksPerNight: String(localized: "Cap any single night at \(Int(target)) drinks.")
        case .maxCaloriesPerWeek: String(localized: "Keep drink calories under \(Int(target)) this week.")
        case .maxMonthlyAvgBAC:
            String(localized: "Your avg BAC across all events this month stays under \(BACFormat.percent(target)).")
        }
    }

    /// How much one tap of − or + moves the target.
    static func step(_ type: ChallengeType) -> Double {
        switch type {
        case .maxCaloriesPerWeek: 50
        case .maxMonthlyAvgBAC: 0.005
        default: 1
        }
    }

    static func range(_ type: ChallengeType) -> ClosedRange<Double> {
        switch type {
        case .maxDrinksPerWeek: 1...50
        case .maxNightsPerMonth: 1...15
        case .dryWeek: 0...0
        case .maxDrinksPerNight: 1...20
        case .maxCaloriesPerWeek: 100...5000
        case .maxMonthlyAvgBAC: 0.005...0.150
        }
    }

    /// The target one step down or up, or nil past the range. A small allowance keeps
    /// steps of 0.005 from falling short of the bound by a rounding error.
    static func stepped(_ target: Double, by direction: Double, for type: ChallengeType) -> Double? {
        let next = target + direction * step(type)
        let bounds = range(type)
        let slack = step(type) / 1000
        guard next >= bounds.lowerBound - slack, next <= bounds.upperBound + slack else { return nil }
        return min(max(next, bounds.lowerBound), bounds.upperBound)
    }

    static func presets(_ type: ChallengeType) -> [(label: String, value: Double)] {
        switch type {
        case .maxDrinksPerWeek: [(String(localized: "Easy"), 14), (String(localized: "Moderate"), 10), (String(localized: "Strict"), 6)]
        case .maxNightsPerMonth: [(String(localized: "Easy"), 6), (String(localized: "Moderate"), 4), (String(localized: "Strict"), 2)]
        case .dryWeek: []
        case .maxDrinksPerNight: [(String(localized: "Easy"), 6), (String(localized: "Moderate"), 4), (String(localized: "Strict"), 2)]
        case .maxCaloriesPerWeek: [(String(localized: "Easy"), 2000), (String(localized: "Moderate"), 1500), (String(localized: "Strict"), 800)]
        case .maxMonthlyAvgBAC: [(String(localized: "Relaxed"), 0.080), (String(localized: "Moderate"), 0.050), (String(localized: "Strict"), 0.030)]
        }
    }

    /// "1500 cal", "0.050%", "10".
    static func value(_ value: Double, for type: ChallengeType) -> String {
        switch type {
        case .maxCaloriesPerWeek: "\(Int(value)) cal"
        case .maxMonthlyAvgBAC: BACFormat.percent(value)
        default: "\(Int(value))"
        }
    }

    static func suggestions(showsCalories: Bool) -> [GoalSuggestion] {
        var all = [
            GoalSuggestion(icon: "wineglass", title: String(localized: "10 drinks / week"), detail: String(localized: "A solid start for most people"),
                           type: .maxDrinksPerWeek, target: 10),
            GoalSuggestion(icon: "moon.fill", title: String(localized: "3 nights / month"), detail: String(localized: "Keep nights out intentional"),
                           type: .maxNightsPerMonth, target: 3),
        ]
        if showsCalories {
            all.append(GoalSuggestion(icon: "flame.fill", title: String(localized: "1,200 cal / week"), detail: String(localized: "Mind what you drink"),
                                      type: .maxCaloriesPerWeek, target: 1200))
        }
        all.append(GoalSuggestion(icon: "waveform.path.ecg", title: String(localized: "Avg BAC under 0.05%"),
                                  detail: String(localized: "A measured night, every night."),
                                  type: .maxMonthlyAvgBAC, target: 0.05))
        return all
    }
}
