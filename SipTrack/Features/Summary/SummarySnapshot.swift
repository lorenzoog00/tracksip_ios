import Foundation
import UIKit

/// Everything a past night's Summary screen draws, as plain values. `SummaryView` builds it
/// from app state; a picture of the screen builds it by hand.
struct SummarySnapshot {
    /// The night's highest estimated level, the screen's headline number.
    struct Peak {
        /// "0.094%".
        let value: String
        /// "Drunk · at 12:40 AM".
        let detail: String
    }

    /// The small alcohol curve under the peak, with a mark for each drink.
    struct Curve {
        let values: [(date: Date, value: Double)]
        let drinks: [Date]
        let start: Date
        let end: Date
    }

    /// One number of the grid.
    struct Stat: Identifiable {
        let id: String
        let value: String
        let label: String
        var isWater = false
    }

    /// The photo story: photos and clips taken that night, and the video if one was saved.
    struct Story {
        let photoCount: Int
        let clipCount: Int
        /// The story has been made once already.
        let created: Bool
        /// Up to three, from the start, the middle and the end of the night.
        let previews: [StoryAsset]
        let hasSavedVideo: Bool
        /// Thumbnails already in hand, by asset id. The others load from the device.
        var thumbnails: [String: UIImage] = [:]
    }

    /// What the morning-plan row says, from `MorningSummaryRow` and the person's settings.
    enum Morning: Equatable {
        case hidden
        /// An old night report or recovery brief: a row that opens it.
        case oldReport
        /// AI reports are off: the row asks to turn them on.
        case enableAI
        /// The check-in night, before its morning.
        case tomorrow
        case checkIn
        /// The plan is being made.
        case building
        case plan(headline: String, isRecovery: Bool)
    }

    /// A moment of the night worth seeing on the chart.
    struct Moment: Identifiable {
        let id: String
        let icon: String
        let title: String
        let detail: String
        let time: Date
        let relatedTime: Date?
    }

    /// How long an activity takes to burn the night's drink calories.
    struct Burn: Identifiable {
        var id: String { name }
        let name: String
        let icon: String
        let duration: String
    }

    /// A drink, a water or a snack, in the order they were logged.
    struct LogRow: Identifiable {
        let id: String
        let label: String
        let time: Date
    }

    let title: String
    /// "Sat, Dec 5 · 9:10 PM – 2:40 AM".
    let dateLine: String
    let peak: Peak?
    let curve: Curve?
    let stats: [Stat]
    let story: Story?
    let morning: Morning
    let moments: [Moment]
    let comparison: NightReview.Comparison?
    /// The night's drink calories, when they are shown and above zero.
    let calories: Int?
    let burns: [Burn]
    let log: [LogRow]
    /// A night report exists, so it can be exported as a PDF.
    let canExportReport: Bool
}

extension SummarySnapshot {
    /// The snapshot of a night, from its review. What comes from elsewhere in app state (the
    /// morning row, the story on this device) is passed in.
    static func make(event: NightEvent, review: NightReview, drinkTypes: [DrinkType],
                     morning: Morning, story: Story?) -> SummarySnapshot {
        let drinks = review.drinkCount
        let peak = drinks > 0 ? review.peak.map {
            Peak(value: SummaryFormat.bac($0.bac), detail: SummaryFormat.peakDetail(bac: $0.bac, at: $0.date))
        } : nil
        let curve = drinks > 0 && !review.timeline.isEmpty ? Curve(
            values: review.timeline.map { (date: $0.date, value: $0.bac) },
            drinks: review.entries.map(\.timestamp),
            // A peak after the night was closed is still on the curve.
            start: event.startTime, end: max(review.end, review.peak?.date ?? review.end)
        ) : nil
        let showsCalories = review.showsCalories && review.calories > 0
        return SummarySnapshot(
            title: event.displayName,
            dateLine: SummaryFormat.dateLine(start: event.startTime, end: event.endTime),
            peak: peak,
            curve: curve,
            stats: stats(review: review, duration: review.end.timeIntervalSince(event.startTime),
                         showsCalories: showsCalories),
            story: story,
            morning: morning,
            moments: review.highlights.map {
                Moment(id: $0.id, icon: $0.icon, title: $0.title, detail: $0.detail,
                       time: $0.time, relatedTime: $0.relatedTime)
            },
            comparison: review.comparison,
            calories: showsCalories ? Int(review.calories) : nil,
            burns: showsCalories ? ActivityEquivalence.allCases.map {
                Burn(name: $0.name, icon: $0.icon, duration: $0.duration(calories: review.calories))
            } : [],
            log: log(review: review, drinkTypes: drinkTypes),
            canExportReport: event.aiReport != nil
        )
    }

    /// Drinks, length and water first, as in the mockup; then calories, standard drinks and
    /// the pace, when the night has them.
    static func stats(review: NightReview, duration: TimeInterval, showsCalories: Bool) -> [Stat] {
        let drinks = review.drinkCount
        var stats = [
            Stat(id: "drinks", value: "\(drinks)", label: drinks == 1 ? "Drink" : "Drinks"),
            Stat(id: "duration", value: SummaryFormat.duration(duration), label: "Duration"),
            Stat(id: "water", value: "\(review.waters.count)", label: "Water", isWater: true),
        ]
        if showsCalories {
            stats.append(Stat(id: "calories", value: "\(Int(review.calories))", label: "Calories"))
        }
        if drinks > 0 {
            stats.append(Stat(id: "standard", value: String(format: "%.1f", review.standardDrinks),
                              label: "Standard drinks"))
        }
        if let minutes = review.minutesPerDrink {
            stats.append(Stat(id: "pace", value: SummaryFormat.duration(minutes * 60), label: "Per drink"))
        }
        return stats
    }

    static func log(review: NightReview, drinkTypes: [DrinkType]) -> [LogRow] {
        let drinks = review.entries.map { entry in
            let name = drinkTypes.first { $0.id == entry.drinkTypeId }?.name ?? "Drink"
            return LogRow(id: "drink-\(entry.id)", label: entry.quantity > 1 ? "\(name) ×\(entry.quantity)" : name,
                          time: entry.timestamp)
        }
        let water = review.waters.map {
            LogRow(id: "water-\($0.id)", label: "Water · \(Int($0.volumeMl)) mL", time: $0.timestamp)
        }
        let food = review.foods.map { LogRow(id: "food-\($0.id)", label: $0.type.displayName, time: $0.timestamp) }
        return (drinks + water + food).sorted { $0.time < $1.time }
    }
}

/// How the Summary writes its numbers and times.
enum SummaryFormat {
    /// "0.094%".
    static func bac(_ value: Double) -> String {
        String(format: "%.3f%%", value)
    }

    /// "Drunk · at 12:40 AM": the level's stage and when it was reached.
    static func peakDetail(bac: Double, at date: Date) -> String {
        "\(IntoxicationStage.stage(for: bac).name) · at \(NightReview.time(date))"
    }

    /// "5h 30m", or "45m" under an hour. Never less than a minute.
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        guard minutes >= 60 else { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    /// "Sat, Dec 5 · 9:10 PM – 2:40 AM"; only the start while the night has no end.
    static func dateLine(start: Date, end: Date?) -> String {
        let day = start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        guard let end else { return "\(day) · \(NightReview.time(start))" }
        return "\(day) · \(NightReview.time(start)) – \(NightReview.time(end))"
    }
}
