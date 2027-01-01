import Foundation

enum WarningSeverity: String { case info, warn, danger }

enum WarningKind: String {
    case pace, calories, bacApproach, bacExceeded, stageUp
}

struct DrinkWarning: Identifiable {
    let id = UUID()
    let kind: WarningKind
    let title: String
    let message: String
    let severity: WarningSeverity
}

struct WarningContext {
    let currentBAC: Double
    let previousBAC: Double
    /// The night's first drink: a night that starts over the limit has no crossing to catch.
    var isFirstDrink = false
    let drivingMode: Bool
    let bacLimit: Double
    let drinksLastHour: Int
    let totalCalories: Double
    var showsCalories = true
    let previousStage: IntoxicationStage
    let currentStage: IntoxicationStage
    let prefs: NotificationPreferences
    let eliminationRate: Double
}

func buildWarnings(context: WarningContext) -> [DrinkWarning] {
    var warnings: [DrinkWarning] = []

    // Driving limit crossed — always warn, even if notifications are off
    if context.drivingMode {
        let limit = BACCalculator.drivingThreshold(limit: context.bacLimit)
        if context.currentBAC >= limit, context.previousBAC < limit || context.isFirstDrink {
            warnings.append(DrinkWarning(
                kind: .bacExceeded,
                title: String(localized: "Do Not Drive"),
                message: String(localized: "Your estimated BAC is over your limit. Arrange a sober ride. This app cannot determine when it is safe to drive."),
                severity: .danger
            ))
        }
    }

    guard context.prefs.enabled else { return warnings }

    if context.drinksLastHour >= context.prefs.drinksPerHour {
        warnings.append(DrinkWarning(
            kind: .pace,
            title: String(localized: "Slow Down"),
            message: context.drinksLastHour > 1 ? String(localized: "You've had \(context.drinksLastHour) drinks in the last hour.") : String(localized: "You've had \(context.drinksLastHour) drink in the last hour."),
            severity: .warn
        ))
    }

    if context.showsCalories && context.totalCalories >= Double(context.prefs.caloriesPerNight) {
        warnings.append(DrinkWarning(
            kind: .calories,
            title: String(localized: "Calorie Limit Reached"),
            message: String(localized: "You've reached \(Int(context.totalCalories)) calories tonight."),
            severity: .info
        ))
    }

    if context.drivingMode {
        let limit = context.bacLimit
        if context.prefs.bacApproachWarning && context.currentBAC >= limit * 0.8 && context.currentBAC < limit {
            warnings.append(DrinkWarning(
                kind: .bacApproach,
                title: String(localized: "Approaching Your Limit"),
                message: String(localized: "Your estimated BAC (\(BACFormat.percent(context.currentBAC))) is nearing your driving limit."),
                severity: .warn
            ))
        }
    }

    if context.prefs.stageChangeWarning &&
       context.currentStage.name != context.previousStage.name &&
       context.currentBAC >= 0.08 {
        warnings.append(DrinkWarning(
            kind: .stageUp,
            title: String(localized: "Stage Change: \(context.currentStage.name)"),
            message: context.currentStage.blurb,
            severity: context.currentBAC >= 0.25 ? .danger : .warn
        ))
    }

    return warnings
}

/// One drink can raise both the "Heads up" and the water nudge, and only one notice shows
/// at a time. The safety warning goes first; the nudge waits until it is dismissed, so it
/// can never replace a warning nobody has read.
enum WarningQueue {
    static func shouldShowWaterNudge(activeWarnings: [DrinkWarning]) -> Bool {
        activeWarnings.isEmpty
    }

    /// The nudge is still owed but off screen (a warning went first, or another notice
    /// took its place and has gone): bring it back only once no warning is pending and
    /// nothing else is showing, so it never covers a notice someone is reading.
    static func shouldRepresentWaterNudge(
        showWaterNudge: Bool, activeWarnings: [DrinkWarning], noticeShowing: Bool
    ) -> Bool {
        showWaterNudge && !noticeShowing && shouldShowWaterNudge(activeWarnings: activeWarnings)
    }
}
