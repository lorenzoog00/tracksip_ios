import Foundation
import UserNotifications

/// The morning's "your video is ready" after a night with photos. The same words every night,
/// nothing of the night in them, as a lock screen is seen by others; its own id prefix, so the
/// morning check-in's clean-ups leave it alone.
enum NightReel {
    static let notificationPrefix = "siptrack.reel-", categoryId = "siptrack.reel"
    static let title = "Last night's video is ready", body = "Made from your photos. Watch it, then share it."
    /// Opens a night's video. Set by `AppContainer`; called by `WaterReminderManager`.
    @MainActor static var onOpen: (@MainActor (String) -> Void)?

    /// Two hours after the morning check-in's time: a night ending at 02:00 gets it at 11:00.
    static func fireDate(nightEnd: Date, now: Date, calendar: Calendar = .current) -> Date? {
        MorningCheckIn.notificationDate(nightEnd: nightEnd, now: now, after: 2 * 3600, calendar: calendar)
    }

    static func notificationRequest(eventId: String, fire: Date, calendar: Calendar = .current) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = categoryId
        content.userInfo = ["eventId": eventId]
        return UNNotificationRequest(identifier: notificationPrefix + eventId, content: content,
                                     trigger: MorningCheckIn.trigger(at: fire, calendar: calendar))
    }

    /// The night a tap opens: only on its own notification, and only the tap itself.
    static func eventToOpen(categoryId category: String, eventId: String?, actionId: String) -> String? {
        category == categoryId && actionId == UNNotificationDefaultActionIdentifier && eventId?.isEmpty == false ? eventId : nil
    }
}
