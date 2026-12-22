import Foundation
import UserNotifications

/// The morning's "your video is ready" after a night that makes a video. The same words every
/// night, nothing of the night in them, as a lock screen is seen by others; the video is made
/// when it is opened, in a few seconds. Its own id prefix, so the check-in's clean-ups leave it.
enum NightReel {
    static let notificationPrefix = "siptrack.reel-"
    static let categoryId = "siptrack.reel"
    static let title = "Your video from last night"
    static let body = "Made from your photos. Tap to watch it and share it."
    /// Opens a night's video. Set by `AppContainer`; called by `WaterReminderManager`.
    @MainActor static var onOpen: (@MainActor (String) -> Void)?

    static func notificationId(eventId: String) -> String { notificationPrefix + eventId }

    /// Two hours after the morning check-in's time (a night ending at 02:00 gets it at 11:00),
    /// or nil once that has passed or falls outside the check-in window.
    static func fireDate(nightEnd: Date, now: Date, calendar: Calendar = .current) -> Date? {
        MorningCheckIn.notificationDate(nightEnd: nightEnd, now: now, after: 2 * 3600, calendar: calendar)
    }

    static func notificationRequest(eventId: String, fire: Date, calendar: Calendar = .current) -> UNNotificationRequest {
        MorningCheckIn.request(id: notificationId(eventId: eventId), title: title, body: body, category: categoryId,
                               eventId: eventId, at: fire, calendar: calendar)
    }

    /// The night a tap opens: only on its own notification, and only the tap itself.
    static func eventToOpen(categoryId category: String, eventId: String?, actionId: String) -> String? {
        guard category == categoryId, actionId == UNNotificationDefaultActionIdentifier, let eventId, !eventId.isEmpty else { return nil }
        return eventId
    }
}
