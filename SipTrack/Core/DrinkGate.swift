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

extension AppState {
    /// The warning to show before adding this drink, or nil when it can be logged
    /// straight away. `size` is already the override (nil when it equals the default).
    func drinkWarning(
        for drinkType: DrinkType, size: ServingSizeOption?, event: NightEvent
    ) -> PendingDrinkWarning? {
        // Compare where the curve is heading, not where it is: a drink logged now
        // shows up in the BAC over the next 30-90 minutes, so the BAC at this
        // instant would let the user drink straight past the line.
        let pBAC = projectedPeakBAC(
            forEventId: event.id, addingDrinkTypeId: drinkType.id, volumeOverrideMl: size?.volumeMl
        )
        let nowBAC = currentBAC(for: event.id)
        let peakWithout = projectedPeakBAC(forEventId: event.id)
        let beta = BACCalculator.eliminationRate(profile: userProfile)
        let driveWarnAt = BACCalculator.drivingWarningThreshold(
            limit: event.bacLimit ?? userProfile.resolvedBACLimit
        )

        guard let t = DrinkGate.threshold(
            drivingMode: event.drivingMode, projectedPeak: pBAC, peakWithout: peakWithout,
            driveWarnAt: driveWarnAt, ceiling: event.targetBAC
        ) else { return nil }

        // Minutes until current BAC has fallen far enough that adding this drink
        // wouldn't cross the threshold. Floored because a zero-tolerance threshold
        // has no finite solution under Michaelis-Menten elimination.
        let hours = BACCalculator.hoursToReduceBAC(
            from: pBAC, to: max(t.value, BACCalculator.bacFloor), beta: beta
        )
        let waitMinutes = max(1, Int(ceil(hours * 60)))

        return PendingDrinkWarning(
            drinkType: drinkType,
            size: size,
            currentBAC: nowBAC,
            projectedBAC: pBAC,
            threshold: t.value,
            thresholdLabel: t.label,
            waitMinutes: waitMinutes
        )
    }
}
