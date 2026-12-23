import Foundation
import UserNotifications

/// The coach's notifications: the weekly and monthly reminders, and the one for a report
/// that just came in. Behind a protocol so a test of `CoachStore` sees what it asked for.
@MainActor
protocol CoachReminders: AnyObject {
    /// Monday 9:00 for the week's report, the 1st at 9:30 for the month's, every time.
    func scheduleRecurring()
    func reportReady(_ type: ReportType, periodLabel: String)
}

/// Through iOS's notification center. `add`: where the requests go, the center unless a test says.
@MainActor
final class SystemCoachReminders: CoachReminders {
    private let add: (UNNotificationRequest) -> Void

    init(add: @escaping (UNNotificationRequest) -> Void = { UNUserNotificationCenter.current().add($0) }) {
        self.add = add
    }

    func scheduleRecurring() {
        add(Self.repeating("siptrack.coach-weekly-reminder", title: String(localized: "Weekly Report Ready"),
                           body: String(localized: "Your weekly health analysis is available in Coach."),
                           at: DateComponents(hour: 9, minute: 0, weekday: 2)))
        add(Self.repeating("siptrack.coach-monthly-reminder", title: String(localized: "Monthly Review Ready"),
                           body: String(localized: "Your monthly health review is available in Coach."),
                           at: DateComponents(day: 1, hour: 9, minute: 30)))
    }

    func reportReady(_ type: ReportType, periodLabel: String) {
        let content = UNMutableNotificationContent()
        switch type {
        case .weekly:
            content.title = String(localized: "Weekly Report Ready")
            content.body = String(localized: "\(periodLabel) — your AI health analysis is ready in Coach.")
        case .monthly:
            content.title = String(localized: "Monthly Review Ready")
            content.body = String(localized: "\(periodLabel) — your monthly AI health review is ready.")
        case .comparison:
            return
        }
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        add(UNNotificationRequest(identifier: "siptrack.coach-\(UUID().uuidString)", content: content, trigger: trigger))
    }

    private static func repeating(_ id: String, title: String, body: String, at time: DateComponents) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        return UNNotificationRequest(identifier: id, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: time, repeats: true))
    }
}
