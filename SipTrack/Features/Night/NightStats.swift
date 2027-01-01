import Foundation

/// What the body is still working through when a night starts: the same account's drinks and
/// food from the `hours` before it, which is as long as a night's alcohol lasts. A night after
/// another inherits the level it left; what it carries counts towards the BAC alone, never
/// towards the night's drinks, calories or log.
struct NightCarryOver {
    static let hours = 12.0
    var drinks: [DrinkEntry] = []
    var food: [FoodEntry] = []
}

extension NightCarryOver {
    init(before event: NightEvent, previous nights: [NightEvent], entries: [DrinkEntry], food: [FoodEntry]) {
        let ids: Set<String> = Set(nights.filter { $0.id != event.id && $0.userId == event.userId }.map(\.id))
        let window: Range<Date> = event.startTime.addingTimeInterval(-Self.hours * 3600)..<event.startTime
        func carried(_ eventId: String, _ time: Date) -> Bool { ids.contains(eventId) && window.contains(time) }
        // "I've just eaten" is declared on a night, not logged as food, so it travels as a meal.
        let declared = nights.compactMap { night -> FoodEntry? in
            guard ids.contains(night.id), let state = night.stomachState, state != .empty else { return nil }
            return FoodEntry(id: "stomach-\(night.id)", eventId: night.id, type: state,
                             timestamp: night.stomachStateTimestamp ?? night.startTime)
        }
        self.drinks = entries.filter { carried($0.eventId, $0.timestamp) }
        self.food = food.filter { carried($0.eventId, $0.timestamp) } + declared.filter { $0.timestamp < window.upperBound }
    }
}

/// One night's logs, as the night's calculations read them.
struct NightLog {
    let event: NightEvent
    let entries: [DrinkEntry]
    let water: [WaterEntry]
    let food: [FoodEntry]
    var carryOver = NightCarryOver()

    /// What was in the stomach when the night started: empty unless the night says otherwise.
    var stomachState: StomachState { event.stomachState ?? .empty }
    /// When that stomach state was set: the night's start unless the night says otherwise.
    var stomachStateTimestamp: Date { event.stomachStateTimestamp ?? event.startTime }

    /// Everything behind the night's level, in time order: what it carried over, then its own.
    var bacEntries: [DrinkEntry] { carryOver.drinks + entries }
    var bacFood: [FoodEntry] { carryOver.food + food }
    /// Where the night's own curve begins, so a carried-over peak belongs to the night before.
    var curveStart: Date? { carryOver.drinks.isEmpty ? nil : event.startTime }

    /// The same night with one more `dtId` logged at `time`, for the numbers before a drink.
    func adding(_ dtId: String, volumeOverrideMl: Double?, at time: Date) -> NightLog {
        let drink = DrinkEntry(
            id: "__projected__", eventId: event.id, drinkTypeId: dtId, timestamp: time,
            quantity: 1, comment: nil, volumeOverrideMl: volumeOverrideMl, abvOverride: nil
        )
        return NightLog(event: event, entries: entries + [drink], water: water, food: food, carryOver: carryOver)
    }

    /// The same night without its last drink, for the numbers just before it.
    var withoutLastDrink: NightLog {
        NightLog(event: event, entries: Array(entries.dropLast()), water: water, food: food, carryOver: carryOver)
    }
}

extension NightLog {
    /// The night's own logs, picked out of everyone's, with what it carried over from the
    /// account's `previous` nights.
    init(_ event: NightEvent, from entries: [DrinkEntry], water: [WaterEntry] = [], food: [FoodEntry] = [],
         previous nights: [NightEvent] = []) {
        self.init(event: event, entries: entries.filter { $0.eventId == event.id },
                  water: water.filter { $0.eventId == event.id }, food: food.filter { $0.eventId == event.id },
                  carryOver: NightCarryOver(before: event, previous: nights, entries: entries, food: food))
    }
}

/// The night's numbers, worked out from its logs alone: the BAC now and ahead, the peak, the
/// totals. Nothing here reads the phone, the clock aside, or changes anything.
enum NightStats {
    /// BAC at `time`, with the night's food and stomach.
    static func currentBAC(_ log: NightLog, drinkTypes: [DrinkType], profile: UserProfile, asOf time: Date = .now) -> Double {
        BACCalculator.currentBAC(
            entries: log.bacEntries, waterEntries: log.water, drinkTypes: drinkTypes, profile: profile,
            eventStart: log.event.startTime, stomachState: log.stomachState,
            stomachStateTimestamp: log.stomachStateTimestamp, foodEntries: log.bacFood, asOf: time
        )
    }

    /// Peak BAC still ahead tonight, optionally with one more drink logged at `now`.
    static func projectedPeakBAC(
        _ log: NightLog, addingDrinkTypeId dtId: String?, volumeOverrideMl: Double?, now: Date,
        drinkTypes: [DrinkType], profile: UserProfile
    ) -> Double {
        let night = dtId.map { log.adding($0, volumeOverrideMl: volumeOverrideMl, at: now) } ?? log
        return BACCalculator.futurePeakBAC(
            timeline(night, drinkTypes: drinkTypes, profile: profile), from: now,
            currentBAC: currentBAC(night, drinkTypes: drinkTypes, profile: profile, asOf: now)
        )
    }

    /// The night's whole BAC curve, past and ahead, with its food and stomach.
    static func timeline(_ log: NightLog, drinkTypes: [DrinkType], profile: UserProfile) -> [BACDataPoint] {
        BACCalculator.bacTimeline(
            entries: log.bacEntries, drinkTypes: drinkTypes, profile: profile,
            eventStart: log.event.startTime, stomachState: log.stomachState,
            stomachStateTimestamp: log.stomachStateTimestamp, foodEntries: log.bacFood, from: log.curveStart
        )
    }

    /// What the drink just logged, the night's last, should warn about: read with the BAC
    /// the screen shows, food and stomach included, with and without that drink.
    static func warningContext(
        afterLastDrinkIn log: NightLog, bacLimit: Double, showsCalories: Bool,
        drinkTypes: [DrinkType], profile: UserProfile
    ) -> WarningContext {
        let bac = currentBAC(log, drinkTypes: drinkTypes, profile: profile)
        let previousBAC = currentBAC(log.withoutLastDrink, drinkTypes: drinkTypes, profile: profile)
        return WarningContext(
            currentBAC: bac,
            previousBAC: previousBAC,
            isFirstDrink: log.entries.count == 1,
            drivingMode: log.event.drivingMode,
            bacLimit: bacLimit,
            drinksLastHour: BACCalculator.drinksInLastHour(entries: log.entries),
            totalCalories: totalCalories(log.entries, drinkTypes: drinkTypes),
            showsCalories: showsCalories,
            previousStage: IntoxicationStage.stage(for: previousBAC),
            currentStage: IntoxicationStage.stage(for: bac),
            prefs: profile.notifications,
            eliminationRate: BACCalculator.eliminationRate(profile: profile)
        )
    }

    /// True when the night's water is behind its drinks.
    static func isBehindOnWater(_ log: NightLog) -> Bool {
        BACCalculator.hydrationLevel(waterEntries: log.water, drinkCount: totalDrinks(log.entries)) == .behind
    }

    /// The night's peak BAC: the top of its curve, food and stomach included, so the calendar,
    /// Nights and Coach show the same peak as the night and its summary (`NightReview.peak`).
    static func peakBAC(_ log: NightLog, drinkTypes: [DrinkType], profile: UserProfile) -> Double {
        peak(timeline(log, drinkTypes: drinkTypes, profile: profile))?.bac ?? 0
    }

    /// What removing one drink does to BAC now and to the peak ahead.
    static func removalImpact(
        removing id: String, _ log: NightLog, drinkTypes: [DrinkType], profile: UserProfile, now: Date
    ) -> BACRemovalImpact {
        BACCalculator.removalImpact(
            removing: id, entries: log.bacEntries, drinkTypes: drinkTypes, profile: profile,
            eventStart: log.event.startTime, stomachState: log.stomachState,
            stomachStateTimestamp: log.stomachStateTimestamp, foodEntries: log.bacFood, asOf: now
        )
    }

    /// What each drink adds to the night's curve, by drink id.
    static func drinkContributions(_ log: NightLog, drinkTypes: [DrinkType], profile: UserProfile) -> [String: Double] {
        BACCalculator.drinkContributions(
            entries: log.bacEntries, drinkTypes: drinkTypes, profile: profile, eventStart: log.event.startTime,
            stomachState: log.stomachState, stomachStateTimestamp: log.stomachStateTimestamp,
            foodEntries: log.bacFood, scoring: Set(log.entries.map(\.id))
        )
    }

    /// The night's average BAC from its start to its end, food and stomach included; 0 while
    /// it has no end.
    static func meanBAC(_ log: NightLog, drinkTypes: [DrinkType], profile: UserProfile) -> Double {
        guard let end = log.event.endTime else { return 0 }
        return BACCalculator.meanBACForEvent(
            entries: log.bacEntries, drinkTypes: drinkTypes, profile: profile, eventStart: log.event.startTime,
            eventEnd: end, stomachState: log.stomachState, stomachStateTimestamp: log.stomachStateTimestamp,
            foodEntries: log.bacFood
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

    /// Where a night's curve ends: when the night was closed, or at a peak still to come then.
    static func curveEnd(_ timeline: [BACDataPoint], closed: Date) -> Date {
        max(closed, peak(timeline)?.date ?? closed)
    }

    /// Calories of these drinks, each scaled by the size it was logged at.
    static func totalCalories(_ entries: [DrinkEntry], drinkTypes: [DrinkType]) -> Double {
        entries.reduce(0.0) { $0 + calories(of: $1, drinkTypes: drinkTypes) }
    }

    /// One drink's calories, at the size it was logged at: the one place they are counted.
    static func calories(of entry: DrinkEntry, drinkTypes: [DrinkType]) -> Double {
        let dt = drinkTypes.first { $0.id == entry.drinkTypeId }
        let vol = entry.volumeOverrideMl ?? dt?.defaultVolumeMl ?? 0
        return dt?.calories(volumeMl: vol, quantity: entry.quantity) ?? 0
    }

    // MARK: - How am I going?

    /// Where the level is heading.
    enum Phase: Equatable {
        case rising
        case atPeak
        /// Falling, this far under the night's peak.
        case falling(belowPeak: Double)
        case zero
    }

    /// Rising while the curve ahead still climbs; at the peak within a little of it, or just
    /// after it; falling after that.
    static func phase(current: Double, projection: [BACDataPoint], peak: BACDataPoint?, now: Date) -> Phase {
        if projection.contains(where: { $0.bac > current + 0.005 }) { return .rising }
        guard let peak, current > 0 else { return .zero }
        let below = peak.bac - current
        if below <= 0.005 || (now.timeIntervalSince(peak.date) < 1200 && below < 0.01) {
            return .atPeak
        }
        return .falling(belowPeak: below)
    }

    /// How long the night's curve has stayed over `limit`, up to the end it was reviewed to.
    static func timeOverLimit(_ review: NightReview, limit: Double) -> TimeInterval {
        review.path.above(limit).seconds
    }

    /// Hours until the level is back to zero for good, drinks still being absorbed included.
    static func hoursToSober(curve: [BACDataPoint], currentBAC: Double, profile: UserProfile,
                             now: Date) -> Double {
        BACCalculator.hoursUntilUnder(BACCalculator.bacFloor, curve: curve, from: now, currentBAC: currentBAC,
                                      beta: BACCalculator.eliminationRate(profile: profile))
    }

    /// Hours until the level is under the driving limit for good, drinks still being absorbed
    /// included: the night screen's "Do not drive" countdown, the lock screen's and Progress's
    /// all read it, so they never disagree. Zero once it stays under.
    static func hoursToDrive(curve: [BACDataPoint], currentBAC: Double, limit: Double,
                             profile: UserProfile, now: Date) -> Double {
        BACCalculator.hoursUntilUnder(BACCalculator.drivingThreshold(limit: limit), curve: curve, from: now,
                                      currentBAC: currentBAC, beta: BACCalculator.eliminationRate(profile: profile))
    }
}
