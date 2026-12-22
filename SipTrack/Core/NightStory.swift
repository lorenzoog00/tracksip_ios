import Foundation

struct StoryMoment: Identifiable {
    enum Kind { case start, media(StoryAsset), peak, end }

    let kind: Kind
    let timestamp: Date
    let bac: Double

    var id: String {
        switch kind {
        case .start: "start"
        case .media(let asset): asset.id
        case .peak: "peak"
        case .end: "end"
        }
    }

    var asset: StoryAsset? {
        if case .media(let asset) = kind { return asset }
        return nil
    }
}

struct NightStory {
    let review: NightReview
    let moments: [StoryMoment]
    let suggestions: [String: String]

    init(review: NightReview, assets: [StoryAsset], state: NightStoryState) {
        self.review = review
        let start = review.event.startTime
        let end = review.end
        let selected = assets.filter { !state.excludedAssetIds.contains($0.id) && $0.timestamp >= start && $0.timestamp <= end }
        guard !selected.isEmpty || review.drinkCount > 0 else {
            moments = []
            suggestions = [:]
            return
        }
        let sessionPeak = review.path.samples.filter { $0.bac > 0 }.max { $0.bac < $1.bac }
        var middle = selected.map { StoryMoment(kind: .media($0), timestamp: $0.timestamp, bac: review.bac(at: $0.timestamp)) }
        if let peak = sessionPeak, !selected.contains(where: { abs($0.timestamp.timeIntervalSince(peak.date)) <= 600 }) {
            middle.append(StoryMoment(kind: .peak, timestamp: peak.date, bac: peak.bac))
        }
        // The opening page is for a night without photos. Over a photo it showed the night's
        // first one at 0.000%, and the next page showed the same photo again.
        let opening = selected.isEmpty
            ? [StoryMoment(kind: .start, timestamp: start, bac: review.bac(at: start))] : []
        let moments = opening
            + middle.sorted { $0.timestamp < $1.timestamp }
            + [StoryMoment(kind: .end, timestamp: end, bac: review.bac(at: end))]
        self.moments = moments

        var facts: [String: String] = [:]
        func add(_ text: String, at date: Date) {
            guard let nearest = moments.filter({ facts[$0.id] == nil }).min(by: {
                abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date))
            }) else { return }
            facts[nearest.id] = text
        }
        if let limit = review.ceiling.line, let crossed = review.path.above(limit).firstCrossing {
            add(String(localized: "The estimated BAC crossed the \(review.ceiling.name.lowercased()) at \(NightReview.time(crossed))").sentence,
                at: crossed)
        }
        if let peak = sessionPeak {
            add(String(localized: "Estimated peak during the night: \(BACFormat.percent(peak.bac)) at \(NightReview.time(peak.date))").sentence,
                at: peak.date)
        }
        if let stretch = review.strongestWindow(seconds: 1800) {
            let drinks = BACCalculator.standardDrinks(alcoholGrams: stretch.grams)
            add(String(localized: "\(NightFormat.decimal(drinks)) standard drinks logged in your busiest 30 minutes."), at: stretch.start)
        }
        if let peak = sessionPeak, let limit = review.ceiling.line, peak.bac >= 2 * limit {
            add(String(localized: "The estimated peak was \(NightFormat.decimal(peak.bac / limit))× the \(review.ceiling.name.lowercased())."),
                at: peak.date)
        }
        if let comparison = review.comparison {
            add(String(localized: "\(NightFormat.decimal(comparison.pace)) standard drinks per hour, compared with \(NightFormat.decimal(comparison.usualPace)) on recent nights."),
                at: end)
        }
        if let water = review.waters.first {
            add(String(localized: "Water logged at \(NightReview.time(water.timestamp))").sentence, at: water.timestamp)
        }
        if let limit = review.ceiling.line, let returned = review.path.above(limit).lastReturn {
            add(String(localized: "The estimate fell below the \(review.ceiling.name.lowercased()) at \(NightReview.time(returned))").sentence, at: returned)
        }
        if let lastPositive = review.timeline.lastIndex(where: { $0.bac > 0 }),
           let zero = review.timeline.dropFirst(lastPositive + 1).first(where: { $0.bac == 0 }), zero.date > end {
            add(String(localized: "Projected to reach 0.000% at \(NightReview.time(zero.date)), assuming no more drinks."), at: end)
        }
        suggestions = facts
    }

    /// The photo behind a page: its own, or for the closing page, which has none, the
    /// night's last. Without it that page reads as a black screen. The opening page is only
    /// there on a night without photos.
    func backdrop(for moment: StoryMoment) -> StoryAsset? {
        switch moment.kind {
        case .start: nil
        case .end: moments.reversed().lazy.compactMap(\.asset).first
        default: moment.asset
        }
    }

    func videoFrameCounts(framesPerSecond: Int) -> [Int] {
        guard framesPerSecond > 0 else { return [] }
        let peakId = moments.filter { $0.id != "start" && $0.id != "end" && $0.bac > 0 }.max { $0.bac < $1.bac }?.id
        return moments.map { moment in
            let seconds: Double
            switch moment.id {
            case "start": seconds = 2.4
            case "end": seconds = 2.2
            default: seconds = moment.id == peakId ? 2.9 : 2
            }
            return Int((seconds * Double(framesPerSecond)).rounded())
        }
    }
}
