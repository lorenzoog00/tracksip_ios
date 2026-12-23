import Foundation

/// Everything the night in progress ("How am I going?") draws, as plain values. Its numbers
/// come from the same `NightReview` as the night's Summary, reviewed up to now, and its grid
/// carries the Summary's cells (`NightStatCells`); only the level now, the peak still ahead
/// and the driving numbers are its own.
struct NightProgressSnapshot {
    /// Where the level is heading (`NightStats.phase`).
    typealias Phase = NightStats.Phase

    /// A drink, a water or food of the timeline, in the order they were logged.
    struct Row: Identifiable, Equatable {
        enum Kind: Equatable {
            case drink(entryId: String)
            case water
            case food
        }

        let id: String
        let kind: Kind
        let symbol: String
        let title: String
        /// "11:20 PM · 35 min later · 153 cal".
        let subtitle: String
        /// "+0.021%" for a drink, what it adds to the level; "250 mL" for a water; none for food.
        let value: String?
    }

    /// The level now, "0.062%".
    let bac: String
    let phase: Phase
    /// The peak first, then the Summary's cells, then the driving ones.
    let cells: [NightStatCell]
    /// The Summary's curve, to now or to the peak still ahead.
    let curve: NightCurve?
    /// The full chart its card opens.
    let chart: NightBACChartData
    let timeline: [Row]
    /// Only tonight's drinks can be taken out: an ended night's summary was built from its drinks.
    let canRemove: Bool
}

extension NightProgressSnapshot {
    /// - Parameters:
    ///   - review: The night up to `now` (`NightStore.nightReview(for:now:)`).
    ///   - currentBAC: The level now, water included (`NightStats.currentBAC`).
    static func make(review: NightReview, currentBAC: Double, drinkTypes: [DrinkType],
                     profile: UserProfile, now: Date) -> NightProgressSnapshot {
        let event = review.event
        let chart = NightBACChartData(
            eventStart: event.startTime, now: now, currentBAC: currentBAC, samples: review.timeline,
            entries: review.entries, drinkTypes: drinkTypes
        )
        let peak = review.drinkCount > 0 ? review.peak : nil
        var cells: [NightStatCell] = []
        if let peak {
            let label = peak.date > now ? String(localized: "Peak ahead") : String(localized: "Peak")
            cells.append(NightStatCell(id: "peak", value: BACFormat.percent(peak.bac),
                                       label: "\(label) · \(NightReview.time(peak.date))", tone: .alcohol))
        }
        cells += NightStatCells.common(review)
        if event.drivingMode {
            cells += drivingCells(review: review, currentBAC: currentBAC, profile: profile, now: now)
        }
        return NightProgressSnapshot(
            bac: BACFormat.percent(currentBAC),
            phase: NightStats.phase(current: currentBAC, projection: chart.projection, peak: peak, now: now),
            cells: cells,
            curve: NightCurve.of(review),
            chart: chart,
            timeline: timeline(review: review, drinkTypes: drinkTypes, profile: profile),
            canRemove: event.isActive
        )
    }

    /// When the level is under the driving limit and when it is back to zero, and how long it
    /// has been over the limit.
    private static func drivingCells(review: NightReview, currentBAC: Double, profile: UserProfile,
                                     now: Date) -> [NightStatCell] {
        let limit = review.event.bacLimit ?? profile.resolvedBACLimit
        let toDrive = NightStats.hoursToDrive(curve: review.timeline, currentBAC: currentBAC, limit: limit,
                                              profile: profile, now: now)
        let drive = toDrive * 60 < 1
            ? NightStatCell(id: "drive", value: String(localized: "Now"), label: String(localized: "Under the limit"))
            : NightStatCell(id: "drive", value: NightFormat.duration(toDrive * 3600),
                            label: String(localized: "Under the limit around \(NightReview.time(now.addingTimeInterval(toDrive * 3600)))"))
        let hours = NightStats.hoursToSober(curve: review.timeline, currentBAC: currentBAC, profile: profile,
                                            now: now)
        let sober = hours * 60 < 1
            ? NightStatCell(id: "sober", value: String(localized: "Now"), label: String(localized: "Sober"))
            : NightStatCell(id: "sober", value: NightFormat.duration(hours * 3600),
                            label: String(localized: "Sober around \(NightReview.time(now.addingTimeInterval(hours * 3600)))"))
        let above = NightStats.timeOverLimit(review, limit: limit)
        let overLimit = above >= 60
            ? NightStatCell(id: "above", value: NightFormat.duration(above), label: String(localized: "Over the limit tonight"),
                            tone: .alcohol)
            : NightStatCell(id: "above", value: String(localized: "None"), label: String(localized: "Over the limit tonight"))
        return [drive, sober, overLimit]
    }

    /// A drink, a water or food, before it becomes a row.
    private enum Logged {
        case drink(DrinkEntry)
        case water(WaterEntry)
        case food(FoodEntry)

        var time: Date {
            switch self {
            case .drink(let entry): entry.timestamp
            case .water(let water): water.timestamp
            case .food(let food): food.timestamp
            }
        }
    }

    private static func timeline(review: NightReview, drinkTypes: [DrinkType], profile: UserProfile) -> [Row] {
        let contributions = NightStats.drinkContributions(review.log, drinkTypes: drinkTypes, profile: profile)
        let logged = (review.entries.map(Logged.drink) + review.waters.map(Logged.water)
                      + review.foods.map(Logged.food))
            .sorted { $0.time < $1.time }
        return logged.indices.map { index -> Row in
            let item = logged[index]
            let minutes = index > 0 ? Int(item.time.timeIntervalSince(logged[index - 1].time) / 60) : 0
            let gap: String? = minutes > 0 ? String(localized: "\(minutes) min later") : nil
            switch item {
            case .drink(let entry):
                return drinkRow(entry, gap: gap, added: contributions[entry.id] ?? 0,
                                showsCalories: review.showsCalories, drinkTypes: drinkTypes)
            case .water(let water):
                return Row(id: "water-\(water.id)", kind: .water, symbol: "drop.fill", title: String(localized: "Water"),
                           subtitle: subtitle(water.timestamp, gap: gap, calories: nil),
                           value: "\(Int(water.volumeMl)) mL")
            case .food(let food):
                return Row(id: "food-\(food.id)", kind: .food, symbol: "fork.knife", title: food.type.displayName,
                           subtitle: subtitle(food.timestamp, gap: gap, calories: nil), value: nil)
            }
        }
    }

    private static func drinkRow(_ entry: DrinkEntry, gap: String?, added: Double, showsCalories: Bool,
                                 drinkTypes: [DrinkType]) -> Row {
        let calories = Int(NightStats.calories(of: entry, drinkTypes: drinkTypes))
        return Row(id: "drink-\(entry.id)", kind: .drink(entryId: entry.id),
                   symbol: drinkTypes.first { $0.id == entry.drinkTypeId }?.sfSymbol ?? "wineglass.fill",
                   title: NightReview.label(entry, drinkTypes: drinkTypes),
                   subtitle: subtitle(entry.timestamp, gap: gap, calories: showsCalories && calories > 0 ? calories : nil),
                   value: "+" + BACFormat.percent(added))
    }

    private static func subtitle(_ time: Date, gap: String?, calories: Int?) -> String {
        ([NightReview.time(time), gap, calories.map { "\($0) cal" }] as [String?])
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

extension NightStats.Phase {
    /// "Still rising", "Falling · 0.030% under the peak".
    var line: String {
        switch self {
        case .rising: String(localized: "Still rising")
        case .atPeak: String(localized: "At its peak")
        case .falling(let below): String(localized: "Falling · \(BACFormat.percent(below)) under the peak")
        case .zero: String(localized: "At zero")
        }
    }
}
