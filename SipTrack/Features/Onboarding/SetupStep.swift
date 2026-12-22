import Foundation

/// A step of the Getting Started checklist. (Not `SignUpStep`: that is the guided sign-up's.)
/// The progress is one bit per step, stored per account (`progressKey`).
enum SetupStep: Int, CaseIterable, Identifiable {
    case water = 0
    case calories = 1
    case analysis = 2
    case firstNight = 3
    case logDrink = 4

    var id: Self { self }
    var flag: Int { 1 << rawValue }

    var title: String {
        switch self {
        case .water: return String(localized: "Water reminders")
        case .calories: return String(localized: "Drink calories")
        case .analysis: return String(localized: "AI night analysis")
        case .firstNight: return String(localized: "Track your first night")
        case .logDrink: return String(localized: "Log a drink")
        }
    }

    var icon: String {
        switch self {
        case .water: return "drop.fill"
        case .calories: return "flame.fill"
        case .analysis: return "sparkles"
        case .firstNight: return "moon.stars.fill"
        case .logDrink: return "wineglass.fill"
        }
    }

    /// What the step is, above its links.
    var explanation: String {
        switch self {
        case .water: return String(localized: "Set an interval, like 25 minutes. Logging water restarts the timer.")
        case .calories: return String(localized: "Enter calories per serving from the label, or set a nightly calorie warning.")
        case .analysis: return String(localized: "Turn on AI reports to review your drinking pace in the night summary.")
        case .firstNight: return String(localized: "Start a night to track drinks, water and food. End it to see your summary.")
        case .logDrink: return String(localized: "Tap to log. Hold any drink for Standard, Large, or Other (mL).")
        }
    }

    static func progressKey(userID: String) -> String {
        "getting-started.v1.\(userID)"
    }

    /// The steps on the list, without the calorie one for people who have turned calories off.
    static func steps(showsCalories: Bool) -> [Self] {
        showsCalories ? allCases : allCases.filter { $0 != .calories }
    }

    static func remaining(in progress: Int, showsCalories: Bool) -> [Self] {
        steps(showsCalories: showsCalories).filter { progress & $0.flag == 0 }
    }

    /// The progress once `step` is checked off, the step to open next, and whether that
    /// checked off the last one (the celebration).
    static func checkingOff(_ step: Self, in progress: Int,
                            showsCalories: Bool) -> (progress: Int, next: Self?, finishedList: Bool) {
        let updated = progress | step.flag
        let left = remaining(in: updated, showsCalories: showsCalories)
        let wasOpen = !remaining(in: progress, showsCalories: showsCalories).isEmpty
        return (updated, left.first, wasOpen && left.isEmpty)
    }
}
