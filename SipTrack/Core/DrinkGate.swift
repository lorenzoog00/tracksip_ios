//
//  DrinkGate.swift
//  SipTrack
//
//  The driving-limit / BAC-ceiling check that runs before a drink is logged.
//  Shared by the night screen and the Social hub so both warn identically.
//

import Foundation

nonisolated enum DrinkGate {
    /// Which line (if any) this drink would cross, and what to call it.
    static func threshold(
        drivingMode: Bool, projectedPeak: Double, peakWithout: Double,
        driveWarnAt: Double, ceiling: Double?
    ) -> (value: Double, label: String)? {
        if drivingMode, projectedPeak >= driveWarnAt {
            // Every drink that keeps a driver at or over the warning line gets the
            // sheet, not only the one that first crosses it.
            return (driveWarnAt, "driving limit")
        } else if let ceiling, projectedPeak >= ceiling, peakWithout < ceiling {
            return (ceiling, "your ceiling")
        }
        return nil
    }
}

/// A drink held back by the check before it is logged: what it would do and how long to
/// wait, for the sheet that asks before logging it anyway.
struct PendingDrinkWarning: Identifiable {
    let drinkType: DrinkType
    let size: ServingSizeOption?
    let currentBAC: Double
    let projectedBAC: Double
    let threshold: Double
    let thresholdLabel: String
    let waitMinutes: Int

    var id: String { drinkType.id }
}
