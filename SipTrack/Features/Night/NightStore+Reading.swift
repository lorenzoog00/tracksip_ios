import Foundation

/// What the nights add up to: which one is running, which are over, and each night's BAC,
/// totals, review and the check before a drink. Every number comes from `NightStats` over
/// the night's own logs, with the profile and the drinks of `sources`.
extension NightStore {
    /// The night this account has running, if any.
    var activeEvent: NightEvent? {
        let uid = sources.uid()
        return events.first { $0.isActive && $0.userId == uid }
    }

    /// This account's ended nights, the latest first. None while signed out.
    var visibleEvents: [NightEvent] {
        guard let uid = sources.uid() else { return [] }
        return events
            .filter { $0.endTime != nil && $0.userId == uid }
            .sorted { $0.startTime > $1.startTime }
    }

    /// The night's own logs, or nil when there is no such night.
    func log(forEventId id: String) -> NightLog? {
        events.first { $0.id == id }.map { log(for: $0) }
    }

    // MARK: - BAC

    func currentBAC(for eventId: String) -> Double {
        log(forEventId: eventId).map {
            NightStats.currentBAC($0, drinkTypes: sources.drinkTypes(), profile: sources.profile())
        } ?? 0
    }

    /// Hours until the night is under the driving limit for good; zero for no such night.
    func hoursToDrive(for eventId: String, limit: Double, now: Date = .now) -> Double {
        guard let log = log(forEventId: eventId) else { return 0 }
        let (drinkTypes, profile) = (sources.drinkTypes(), sources.profile())
        return NightStats.hoursToDrive(
            curve: NightStats.timeline(log, drinkTypes: drinkTypes, profile: profile),
            currentBAC: NightStats.currentBAC(log, drinkTypes: drinkTypes, profile: profile, asOf: now),
            limit: limit, profile: profile, now: now
        )
    }

    /// Hours until the night is back to zero for good; zero for no such night.
    func hoursToSober(for eventId: String, now: Date = .now) -> Double {
        guard let log = log(forEventId: eventId) else { return 0 }
        let (drinkTypes, profile) = (sources.drinkTypes(), sources.profile())
        return NightStats.hoursToSober(
            curve: NightStats.timeline(log, drinkTypes: drinkTypes, profile: profile),
            currentBAC: NightStats.currentBAC(log, drinkTypes: drinkTypes, profile: profile, asOf: now),
            profile: profile, now: now
        )
    }

    /// Peak BAC still ahead tonight, optionally with one more drink logged now.
    /// Used to warn before a drink rather than after the BAC has already risen.
    func projectedPeakBAC(forEventId eventId: String, addingDrinkTypeId dtId: String? = nil,
                          volumeOverrideMl: Double? = nil, now: Date = .now) -> Double {
        log(forEventId: eventId).map {
            NightStats.projectedPeakBAC($0, addingDrinkTypeId: dtId, volumeOverrideMl: volumeOverrideMl,
                                        now: now, drinkTypes: sources.drinkTypes(), profile: sources.profile())
        } ?? 0
    }

    /// The night's estimated peak BAC, food included, as every screen shows it.
    func peakBAC(for event: NightEvent) -> Double {
        NightStats.peakBAC(log(for: event), drinkTypes: sources.drinkTypes(), profile: sources.profile())
    }

    /// The night's curve for its card, over the same stretch as on its Summary (`NightCurve`).
    func curve(for event: NightEvent, now: Date = .now) -> BACPath {
        let timeline = NightStats.timeline(log(for: event), drinkTypes: sources.drinkTypes(), profile: sources.profile())
        return BACPath(timeline: timeline, start: event.startTime,
                       end: NightStats.curveEnd(timeline, closed: event.endTime ?? now))
    }

    /// What removing this drink does to BAC now and to the peak ahead, for the
    /// confirmation before removing it. Nil once the drink or its night is gone.
    func removalImpact(ofEntry id: String, now: Date = .now) -> BACRemovalImpact? {
        guard let entry = entries.first(where: { $0.id == id }), let log = log(forEventId: entry.eventId) else { return nil }
        return NightStats.removalImpact(removing: id, log, drinkTypes: sources.drinkTypes(),
                                        profile: sources.profile(), now: now)
    }

    // MARK: - Totals

    /// How much water the person drinks at a time, by their last glass: what a quick add logs
    /// and the Water sheet opens at.
    var usualWaterMl: Double {
        waterEntries.max { $0.timestamp < $1.timestamp }.map { WaterAmount.clamped($0.volumeMl) } ?? WaterAmount.glass
    }

    func totalDrinks(for eventId: String) -> Int { NightStats.totalDrinks(drinks(on: eventId)) }
    func totalCalories(for eventId: String) -> Double {
        NightStats.totalCalories(drinks(on: eventId), drinkTypes: sources.drinkTypes())
    }

    // MARK: - Review and the check before a drink

    /// A night's review as of `now`: a night in progress ends there.
    func nightReview(for event: NightEvent, now: Date = .now) -> NightReview {
        NightReview(event: event, entries: entries, waters: waterEntries, foods: foodEntries,
                    drinkTypes: sources.drinkTypes(), profile: sources.profile(),
                    previousEvents: visibleEvents, carryOver: log(for: event).carryOver, now: now)
    }

    /// The warning to show before adding this drink, or nil when it can be logged
    /// straight away. `size` is already the override (nil when it equals the default).
    func drinkWarning(for drinkType: DrinkType, size: ServingSizeOption?, event: NightEvent) -> PendingDrinkWarning? {
        let profile = sources.profile()
        // Compare where the curve is heading, not where it is: a drink logged now
        // shows up in the BAC over the next 30-90 minutes, so the BAC at this
        // instant would let the user drink straight past the line.
        let pBAC = projectedPeakBAC(forEventId: event.id, addingDrinkTypeId: drinkType.id, volumeOverrideMl: size?.volumeMl)
        let driveWarnAt = BACCalculator.drivingWarningThreshold(limit: event.bacLimit ?? profile.resolvedBACLimit)

        guard let t = DrinkGate.threshold(
            drivingMode: event.drivingMode, projectedPeak: pBAC, peakWithout: projectedPeakBAC(forEventId: event.id),
            driveWarnAt: driveWarnAt, ceiling: event.targetBAC
        ) else { return nil }

        // Minutes until current BAC has fallen far enough that adding this drink
        // wouldn't cross the threshold. Floored because a zero-tolerance threshold
        // has no finite solution under Michaelis-Menten elimination.
        let hours = BACCalculator.hoursToReduceBAC(
            from: pBAC, to: max(t.value, BACCalculator.bacFloor), beta: BACCalculator.eliminationRate(profile: profile)
        )
        return PendingDrinkWarning(
            drinkType: drinkType, size: size, currentBAC: currentBAC(for: event.id), projectedBAC: pBAC,
            threshold: t.value, thresholdLabel: t.label, waitMinutes: max(1, Int(ceil(hours * 60)))
        )
    }
}
