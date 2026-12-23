import Foundation
import UIKit

/// Everything a past night's Summary screen draws, as plain values. `SummaryScreen` builds it
/// from app state; a picture of the screen builds it by hand.
struct SummarySnapshot {
    /// The night's highest estimated level, the screen's headline number.
    struct Peak {
        /// "0.094%".
        let value: String
        /// "Drunk · at 12:40 AM".
        let detail: String
    }

    /// The photo story: photos and clips taken that night, and the video if one was saved.
    struct Story {
        let photoCount: Int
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
    let curve: NightCurve?
    /// The grid, the same cells as the night in progress (`NightStatCells`).
    let stats: [NightStatCell]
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
            Peak(value: BACFormat.percent($0.bac), detail: SummaryFormat.peakDetail(bac: $0.bac, at: $0.date))
        } : nil
        let showsCalories = review.showsCalories && review.calories > 0
        return SummarySnapshot(
            title: event.displayName,
            dateLine: SummaryFormat.dateLine(start: event.startTime, end: event.endTime),
            peak: peak,
            curve: NightCurve.of(review),
            stats: NightStatCells.common(review),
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

    static func log(review: NightReview, drinkTypes: [DrinkType]) -> [LogRow] {
        let drinks = review.entries.map {
            LogRow(id: "drink-\($0.id)", label: NightReview.label($0, drinkTypes: drinkTypes), time: $0.timestamp)
        }
        let water = review.waters.map {
            LogRow(id: "water-\($0.id)", label: String(localized: "Water · \(Int($0.volumeMl)) mL"), time: $0.timestamp)
        }
        let food = review.foods.map { LogRow(id: "food-\($0.id)", label: $0.type.displayName, time: $0.timestamp) }
        return (drinks + water + food).sorted { $0.time < $1.time }
    }
}

/// How the Summary writes its headline and dates; its numbers are `NightFormat`'s and `BACFormat`'s.
enum SummaryFormat {
    /// "Drunk · at 12:40 AM": the level's stage and when it was reached.
    static func peakDetail(bac: Double, at date: Date) -> String {
        String(localized: "\(IntoxicationStage.stage(for: bac).name) · at \(NightReview.time(date))")
    }

    /// "Sat, Dec 5 · 9:10 PM – 2:40 AM"; only the start while the night has no end.
    static func dateLine(start: Date, end: Date?) -> String {
        let day = start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        guard let end else { return "\(day) · \(NightReview.time(start))" }
        return "\(day) · \(NightReview.time(start)) – \(NightReview.time(end))"
    }
}
