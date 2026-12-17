import Foundation

/// One night's logs, as the night's calculations read them.
struct NightLog {
    let event: NightEvent
    let entries: [DrinkEntry]
    let water: [WaterEntry]
    let food: [FoodEntry]

    /// What was in the stomach when the night started: empty unless the night says otherwise.
    var stomachState: StomachState { event.stomachState ?? .empty }
    /// When that stomach state was set: the night's start unless the night says otherwise.
    var stomachStateTimestamp: Date { event.stomachStateTimestamp ?? event.startTime }
}

/// The night's numbers, worked out from its logs alone: the BAC now and ahead, the peak, the
/// totals. Nothing here reads the phone, the clock aside, or changes anything.
enum NightStats {
    /// BAC right now, with the night's water, food and stomach.
    static func currentBAC(_ log: NightLog, drinkTypes: [DrinkType], profile: UserProfile) -> Double {
        BACCalculator.currentBAC(
            entries: log.entries,
            waterEntries: log.water,
            drinkTypes: drinkTypes,
            profile: profile,
            eventStart: log.event.startTime,
            stomachState: log.stomachState,
            stomachStateTimestamp: log.stomachStateTimestamp,
            foodEntries: log.food
        )
    }

    /// BAC that would result from logging one `drinkTypeId` right now.
    static func projectedBAC(
        _ log: NightLog, addingDrinkTypeId dtId: String, volumeOverrideMl: Double?,
        drinkTypes: [DrinkType], profile: UserProfile
    ) -> Double {
        let hypothetical = DrinkEntry(
            id: "__projected__",
            eventId: log.event.id,
            drinkTypeId: dtId,
            timestamp: Date(),
            quantity: 1,
            comment: nil,
            volumeOverrideMl: volumeOverrideMl,
            abvOverride: nil
        )
        return BACCalculator.currentBAC(
            entries: log.entries + [hypothetical],
            waterEntries: log.water,
            drinkTypes: drinkTypes,
            profile: profile,
            eventStart: log.event.startTime,
            stomachState: log.stomachState,
            stomachStateTimestamp: log.stomachStateTimestamp,
            foodEntries: log.food
        )
    }

    /// Peak BAC still ahead tonight, optionally with one more drink logged at `now`.
    static func projectedPeakBAC(
        _ log: NightLog, addingDrinkTypeId dtId: String?, volumeOverrideMl: Double?, now: Date,
        drinkTypes: [DrinkType], profile: UserProfile
    ) -> Double {
        var eventEntries = log.entries
        if let dtId {
            eventEntries.append(DrinkEntry(
                id: "__projected__", eventId: log.event.id, drinkTypeId: dtId, timestamp: now,
                quantity: 1, comment: nil, volumeOverrideMl: volumeOverrideMl, abvOverride: nil
            ))
        }
        let points = BACCalculator.bacTimeline(
            entries: eventEntries, drinkTypes: drinkTypes, profile: profile,
            eventStart: log.event.startTime, stomachState: log.stomachState,
            stomachStateTimestamp: log.stomachStateTimestamp, foodEntries: log.food
        )
        let nowBAC = BACCalculator.currentBAC(
            entries: eventEntries, waterEntries: [], drinkTypes: drinkTypes, profile: profile,
            eventStart: log.event.startTime, stomachState: log.stomachState,
            stomachStateTimestamp: log.stomachStateTimestamp, foodEntries: log.food, asOf: now
        )
        return BACCalculator.futurePeakBAC(points, from: now, currentBAC: nowBAC)
    }

    /// The night's estimated peak BAC, worked out as the calendar does: drinks only.
    static func peakBAC(_ log: NightLog, drinkTypes: [DrinkType], profile: UserProfile) -> Double {
        BACCalculator.estimatePeakBAC(
            entries: log.entries,
            drinkTypes: drinkTypes,
            weightKg: profile.weightKg,
            sex: profile.sex,
            eventStart: log.event.startTime,
            r: BACCalculator.profileR(profile: profile),
            beta: BACCalculator.eliminationRate(profile: profile)
        )
    }

    /// What removing one drink does to BAC now and to the peak ahead.
    static func removalImpact(
        removing id: String, _ log: NightLog, drinkTypes: [DrinkType], profile: UserProfile, now: Date
    ) -> BACRemovalImpact {
        BACCalculator.removalImpact(
            removing: id,
            entries: log.entries,
            drinkTypes: drinkTypes,
            profile: profile,
            eventStart: log.event.startTime,
            stomachState: log.stomachState,
            stomachStateTimestamp: log.stomachStateTimestamp,
            foodEntries: log.food,
            asOf: now
        )
    }

    /// Drinks logged, counting each serving of a round.
    static func totalDrinks(_ entries: [DrinkEntry]) -> Int {
        entries.reduce(0) { $0 + $1.quantity }
    }

    /// Minutes from one drink to the next, on average; nil with fewer than two. From the
    /// first to the last, so the hours after the last one don't stretch it.
    static func minutesPerDrink(_ entries: [DrinkEntry]) -> Double? {
        let count = totalDrinks(entries)
        guard count > 1, let first = entries.map(\.timestamp).min(), let last = entries.map(\.timestamp).max(),
              last > first else { return nil }
        return last.timeIntervalSince(first) / 60 / Double(count - 1)
    }

    /// The highest point of a night's curve, the part still ahead included; nil while it is flat.
    static func peak(_ timeline: [BACDataPoint]) -> BACDataPoint? {
        timeline.filter { $0.bac > 0 }.max { $0.bac < $1.bac }
    }

    /// Calories of these drinks, each scaled by the size it was logged at.
    static func totalCalories(_ entries: [DrinkEntry], drinkTypes: [DrinkType]) -> Double {
        entries.reduce(0.0) { sum, e in
            let dt = drinkTypes.first { $0.id == e.drinkTypeId }
            let vol = e.volumeOverrideMl ?? dt?.defaultVolumeMl ?? 0
            return sum + (dt?.calories(volumeMl: vol, quantity: e.quantity) ?? 0)
        }
    }
}
