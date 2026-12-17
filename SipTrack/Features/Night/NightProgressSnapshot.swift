import Foundation

/// Everything the night in progress ("How am I going?") draws, as plain values. Its numbers
/// come from the same `NightReview` as the night's Summary, reviewed up to now, and its grid
/// carries the Summary's cells (`NightStatCells`); only the level now, the peak still ahead
/// and the driving numbers are its own.
struct NightProgressSnapshot {
    /// Where the level is heading.
    enum Phase: Equatable {
        case rising
        case atPeak
        /// Falling, this far under the night's peak.
        case falling(belowPeak: Double)
        case zero

        var line: String {
            switch self {
            case .rising: "Still rising"
            case .atPeak: "At its peak"
            case .falling(let below): "Falling · \(NightFormat.bac(below)) under the peak"
            case .zero: "At zero"
            }
        }
    }

    /// A drink or a water of the timeline, in the order they were logged.
    struct Row: Identifiable, Equatable {
        enum Kind: Equatable {
            case drink(entryId: String)
            case water
        }

        let id: String
        let kind: Kind
        let symbol: String
        let title: String
        /// "11:20 PM · 35 min later · 153 cal".
        let subtitle: String
        /// "+0.021%" for a drink, what it adds to the level; "250 mL" for a water.
        let value: String
        /// Its time, for the removal question.
        let time: Date
    }

    /// The level now, "0.062%".
    let bac: String
    let phase: Phase
    /// The peak first, then the Summary's cells, then the driving ones.
    let cells: [NightStatCell]
    /// The Summary's curve, to now or to the peak still ahead.
    let curve: SummarySnapshot.Curve?
    /// The full chart its card opens.
    let chart: NightBACChartData
    let timeline: [Row]
    /// Only tonight's drinks can be taken out: an ended night's summary was built from its drinks.
    let canRemove: Bool
}

extension NightProgressSnapshot {
    /// - Parameters:
    ///   - review: The night up to `now` (`AppState.nightReview(for:now:)`).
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
            let label = peak.date > now ? "Peak ahead" : "Peak"
            cells.append(NightStatCell(id: "peak", value: NightFormat.bac(peak.bac),
                                       label: "\(label) · \(NightReview.time(peak.date))", tone: .alcohol))
        }
        cells += NightStatCells.common(review)
        if event.drivingMode {
            cells += drivingCells(review: review, currentBAC: currentBAC, profile: profile, now: now)
        }
        return NightProgressSnapshot(
            bac: NightFormat.bac(currentBAC),
            phase: phase(current: currentBAC, projection: chart.projection, peak: peak, now: now),
            cells: cells,
            curve: SummarySnapshot.Curve.of(review),
            chart: chart,
            timeline: timeline(review: review, drinkTypes: drinkTypes, profile: profile),
            canRemove: event.isActive
        )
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

    /// How long until sober, and how long the level has been over the driving limit.
    private static func drivingCells(review: NightReview, currentBAC: Double, profile: UserProfile,
                                     now: Date) -> [NightStatCell] {
        let limit = review.event.bacLimit ?? profile.resolvedBACLimit
        let hours = BACCalculator.hoursToZeroBAC(currentBAC, profile: profile)
        let sober = currentBAC < 0.005
            ? NightStatCell(id: "sober", value: "Now", label: "Sober")
            : NightStatCell(id: "sober", value: NightFormat.duration(hours * 3600),
                            label: "Sober around \(NightReview.time(now.addingTimeInterval(hours * 3600)))")
        let above = review.path.above(limit).seconds
        let overLimit = above >= 60
            ? NightStatCell(id: "above", value: NightFormat.duration(above), label: "Over the limit tonight",
                            tone: .alcohol)
            : NightStatCell(id: "above", value: "None", label: "Over the limit tonight")
        return [sober, overLimit]
    }

    /// A drink or a water, before it becomes a row.
    private enum Logged {
        case drink(DrinkEntry)
        case water(WaterEntry)

        var time: Date {
            switch self {
            case .drink(let entry): entry.timestamp
            case .water(let water): water.timestamp
            }
        }
    }

    private static func timeline(review: NightReview, drinkTypes: [DrinkType], profile: UserProfile) -> [Row] {
        let contributions = BACCalculator.drinkContributions(
            entries: review.entries, drinkTypes: drinkTypes, profile: profile,
            eventStart: review.event.startTime, stomachState: review.event.stomachState ?? .empty,
            stomachStateTimestamp: review.event.stomachStateTimestamp, foodEntries: review.foods
        )
        let logged = (review.entries.map(Logged.drink) + review.waters.map(Logged.water))
            .sorted { $0.time < $1.time }
        return logged.indices.map { index -> Row in
            let item = logged[index]
            let minutes = index > 0 ? Int(item.time.timeIntervalSince(logged[index - 1].time) / 60) : 0
            let gap: String? = minutes > 0 ? "\(minutes) min later" : nil
            switch item {
            case .drink(let entry):
                return drinkRow(entry, gap: gap, added: contributions[entry.id] ?? 0,
                                showsCalories: review.showsCalories, drinkTypes: drinkTypes)
            case .water(let water):
                return Row(id: "water-\(water.id)", kind: .water, symbol: "drop.fill", title: "Water",
                           subtitle: subtitle(water.timestamp, gap: gap, calories: nil),
                           value: "\(Int(water.volumeMl)) mL", time: water.timestamp)
            }
        }
    }

    private static func drinkRow(_ entry: DrinkEntry, gap: String?, added: Double, showsCalories: Bool,
                                 drinkTypes: [DrinkType]) -> Row {
        let type = drinkTypes.first { $0.id == entry.drinkTypeId }
        let name = type?.name ?? "Drink"
        let calories = Int(NightStats.totalCalories([entry], drinkTypes: drinkTypes))
        return Row(id: "drink-\(entry.id)", kind: .drink(entryId: entry.id),
                   symbol: type?.sfSymbol ?? "wineglass.fill",
                   title: entry.quantity > 1 ? "\(name) ×\(entry.quantity)" : name,
                   subtitle: subtitle(entry.timestamp, gap: gap, calories: showsCalories && calories > 0 ? calories : nil),
                   value: String(format: "+%.3f%%", added),
                   time: entry.timestamp)
    }

    private static func subtitle(_ time: Date, gap: String?, calories: Int?) -> String {
        ([NightReview.time(time), gap, calories.map { "\($0) cal" }] as [String?])
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}
