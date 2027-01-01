import Foundation
import UserNotifications

/// A night of mine worth going back to, as its notification says it and as the bell keeps it:
/// ready the morning after, then a month, 100 days and each year later. Its photos are only
/// on this phone, so no server knows of it.
nonisolated struct NightMoment: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case ready(weekday: String)
        case month, hundredDays
        case years(Int)

        /// Which of two memories in the same week is sent: the older the night, the rarer.
        fileprivate var rank: Int {
            switch self {
            case .ready: 0
            case .month: 1
            case .hundredDays: 2
            case .years(let count): 2 + count
            }
        }
    }

    let kind: Kind
    let eventId: String
    /// When its notification goes out.
    let at: Date
    let photos: Int
    let drinks: Int
    /// The photo its row shows.
    var coverId: String?
    /// Its recap was opened from here: no longer unseen.
    var opened = false

    var id: String { "m_\(kind.rank)_\(eventId)" }

    var title: String {
        switch kind {
        case .ready(let weekday): String(localized: "Your \(weekday) night is ready")
        case .month: String(localized: "On this day, a month ago")
        case .hundredDays: String(localized: "On this day, 100 days ago")
        case .years(let count): String(localized: "On this day, \(count) years ago")
        }
    }

    /// "14 photos and 6 drinks."
    var summary: String { MorningCheckIn.summary(photos: photos, drinks: drinks) }

    // MARK: - Its notification

    static let categoryId = "siptrack.memory"
    static let notificationPrefix = "siptrack.memory-"
    var notificationId: String { Self.notificationPrefix + id }

    /// Only words: a photo of a night never shows on a lock screen.
    func notificationRequest(calendar: Calendar = .current) -> UNNotificationRequest {
        MorningCheckIn.notificationRequest(
            id: notificationId, category: Self.categoryId, eventId: eventId, at: at,
            text: (title, summary + " " + String(localized: "Tap to relive it.")), calendar: calendar)
    }
}

/// Which nights come back, and when.
nonisolated enum NightMemories {
    /// Memories go out in the evening, once the day's work is over.
    static let hour = 18
    /// How long a row stays in the bell, as the server's do.
    static let keptDays = 30
    /// A night whose alcohol level reached the app's danger warning never comes back.
    static let peakLimit = 0.25

    /// When a night comes back between `from` and `to`. One that started before 5 AM belongs
    /// to the evening before (`MorningPlanDisplay.nightWeekday`).
    static func dates(nightStart: Date, from: Date, to: Date,
                      calendar: Calendar = .current) -> [(kind: NightMoment.Kind, at: Date)] {
        let evening = calendar.startOfDay(for: nightStart.addingTimeInterval(-5 * 3600))
        let years = max(0, calendar.dateComponents([.year], from: evening, to: to).year ?? 0)
        let later: [(NightMoment.Kind, DateComponents)] =
            [(.month, DateComponents(month: 1)), (.hundredDays, DateComponents(day: 100))]
            + (0..<years).map { (.years($0 + 1), DateComponents(year: $0 + 1)) }
        return later.compactMap { kind, step in
            guard let day = calendar.date(byAdding: step, to: evening),
                  let at = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day),
                  at > from, at <= to else { return nil }
            return (kind, at)
        }
    }

    /// At most one memory a week, the rarest, and the later of two alike. Weeks run from
    /// Thursday: a weekend's nights come back around the next one, or on the Sunday and
    /// Monday 100 days on, which are then the same week. Worked out from the nights alone, so
    /// the bell keeps the ones that were sent.
    static func onePerWeek(_ memories: [NightMoment], calendar: Calendar = .current) -> [NightMoment] {
        // 1970 began on a Thursday.
        let weeks = Dictionary(grouping: memories) { memory in
            let local = memory.at.timeIntervalSince1970 + Double(calendar.timeZone.secondsFromGMT(for: memory.at))
            return Int(local / (7 * 86_400))
        }
        return weeks.values
            .compactMap { $0.max { ($0.kind.rank, $0.at, $0.eventId) < ($1.kind.rank, $1.at, $1.eventId) } }
            .sorted { $0.at < $1.at }
    }
}

/// The nights the bell mixes in with what the server sent (`ReportsStore` in the app).
@MainActor
protocol NightMomentsSource: AnyObject {
    /// The last 30 days' moments.
    func recentMoments(now: Date) -> [NightMoment]
    /// Its recap was opened, from its notification or its row.
    func momentsOpened(eventId: String)
}
