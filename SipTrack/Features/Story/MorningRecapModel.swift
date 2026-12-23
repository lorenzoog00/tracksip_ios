import Foundation

/// What the recap shows, worked out from the night: a cover, each photo with the level, the
/// drink and the time it was taken at, and the night in numbers. No captions and no
/// reactions; a photo gets a label only at the first drink, the peak and the end.
extension MorningRecapContent.Model {
    init(review: NightReview, photos assets: [StoryAsset], drinkTypes: [DrinkType],
         offersCheckIn: Bool, calendar: Calendar = .current) {
        let start = review.event.startTime
        let end = review.end
        let entries = review.entries.sorted { $0.timestamp < $1.timestamp }
        let taken = assets.filter { $0.timestamp >= start && $0.timestamp <= end }
            .sorted { $0.timestamp < $1.timestamp }
        let photos = taken.map { asset in
            Photo(asset: asset, bac: review.bac(at: asset.timestamp),
                  drinksSoFar: entries.filter { $0.timestamp <= asset.timestamp }, drinkTypes: drinkTypes)
        }
        let peak = review.peak.flatMap { $0.bac > 0 ? $0 : nil }
        let labels = Self.labels(for: photos.map(\.timestamp), firstDrinkAt: entries.first?.timestamp,
                                 secondDrinkAt: entries.dropFirst().first?.timestamp,
                                 peakAt: peak?.date, peakBAC: peak?.bac ?? 0)
        let weekday = MorningPlanDisplay.nightWeekday(start: start, calendar: calendar)
        let minutes = max(0, Int(end.timeIntervalSince(start) / 60))
        let drinks = review.drinkCount

        self.title = String(localized: "\(weekday) Night")
        self.cover = Cover(
            date: start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
            line: [taken.isEmpty ? nil : String(localized: "\(taken.count) photos"), String(localized: "\(drinks) drinks"),
                   String(localized: "\(NightReview.duration(minutes)) out")].compactMap { $0 }.joined(separator: " · "),
            photoId: taken.first?.id)
        self.photos = zip(photos, labels).map { photo, label in
            var photo = photo
            photo.label = label
            return photo
        }
        self.curve = review.timeline.map { (date: $0.date, value: $0.bac) }
        self.curveStart = start
        self.curveEnd = end
        self.stats = [
            peak.map { Stat(value: BACFormat.percent($0.bac), label: String(localized: "Peak"), detail: NightReview.time($0.date),
                            tone: .alcohol) },
            Stat(value: "\(drinks)", label: drinks == 1 ? String(localized: "Drink") : String(localized: "Drinks")),
            Stat(value: NightReview.duration(minutes), label: String(localized: "Out")),
            Stat(value: "\(review.waters.count)", label: review.waters.count == 1 ? String(localized: "Water") : String(localized: "Waters"),
                 tone: .water),
            taken.isEmpty ? nil : Stat(value: "\(taken.count)", label: taken.count == 1 ? String(localized: "Photo") : String(localized: "Photos")),
            entries.last.map { Stat(value: NightReview.time($0.timestamp), label: String(localized: "Last drink")) },
        ].compactMap { $0 }
        self.offersCheckIn = offersCheckIn
    }

    /// One label per photo, at most one photo per label. The peak wins over the first drink,
    /// and the first drink over the last photo. A night that reached Danger gets none.
    static func labels(for times: [Date], firstDrinkAt: Date?, secondDrinkAt: Date?,
                       peakAt: Date?, peakBAC: Double) -> [Photo.Label?] {
        var labels = [Photo.Label?](repeating: nil, count: times.count)
        guard !times.isEmpty, IntoxicationStage.stage(for: peakBAC).level != .danger else { return labels }
        if let peakAt, let nearest = times.indices.min(by: {
            abs(times[$0].timeIntervalSince(peakAt)) < abs(times[$1].timeIntervalSince(peakAt))
        }), abs(times[nearest].timeIntervalSince(peakAt)) <= peakWindow {
            labels[nearest] = .peak
        }
        if let firstDrinkAt, let first = times.firstIndex(where: { time in
            time >= firstDrinkAt && (secondDrinkAt.map { time < $0 } ?? true)
        }), labels[first] == nil {
            labels[first] = .firstDrink
        }
        if times.count > 1, labels[times.count - 1] == nil {
            labels[times.count - 1] = .lastPhoto
        }
        return labels
    }

    /// How close to the peak a photo must be to be the peak's.
    static let peakWindow: TimeInterval = 30 * 60


    /// "11:42 PM" as "11:42" and "PM"; a 24-hour clock has no second part.
    static func clock(_ date: Date) -> (time: String, period: String) {
        let parts = NightReview.time(date).split(whereSeparator: \.isWhitespace)
        guard parts.count > 1 else { return (NightReview.time(date), "") }
        return (parts.dropLast().joined(separator: " "), String(parts[parts.count - 1]))
    }
}

extension MorningRecapContent.Model.Photo {
    init(asset: StoryAsset, bac: Double, drinksSoFar: [DrinkEntry], drinkTypes: [DrinkType]) {
        let stage = IntoxicationStage.stage(for: bac)
        let clock = MorningRecapContent.Model.clock(asset.timestamp)
        self.init(id: asset.id, timestamp: asset.timestamp, label: nil, bac: bac,
                  bacText: BACFormat.text(bac), stage: stage.name,
                  drinkNumber: NightStats.totalDrinks(drinksSoFar),
                  drinkName: drinksSoFar.last.map { last in
                      drinkTypes.first { $0.id == last.drinkTypeId }?.name ?? String(localized: "Drink")
                  } ?? String(localized: "No drinks yet"),
                  time: clock.time, period: clock.period)
    }
}
