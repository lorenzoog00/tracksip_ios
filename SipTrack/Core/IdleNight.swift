//
//  IdleNight.swift
//  SipTrack
//
//  A running night with nothing logged: after 2 hours the phone asks whether it is still
//  on, and 5 hours later with no answer the night ends. A local notification can't run
//  code, so the night is ended the next time the app runs (`AppState.endIdleNight`). Its
//  lock-screen card doesn't wait: the push server closes it at `deadline`.
//

import Foundation
import UserNotifications

nonisolated enum IdleNight {
    static let askAfter: TimeInterval = 2 * 3600
    static let endAfter: TimeInterval = askAfter + 5 * 3600
    /// How long a night ended this way lasts past its last activity.
    static let tail: TimeInterval = 3600

    static let categoryId = "siptrack.idle-night"
    static let notificationId = "siptrack.idle-night"
    static let stillOutAction = "siptrack.idle-night.still-out"
    static let endAction = "siptrack.idle-night.end"

    enum Answer: Equatable {
        case stillOut
        case end
        /// The notification itself was tapped.
        case open
    }

    /// The last sign of life: the start, a log, or an answer to the question.
    static func lastActivity(started: Date, logs: [Date], answered: Date?) -> Date {
        ([started, answered].compactMap { $0 } + logs).max() ?? started
    }

    /// How long until the question, or nil once its time has passed.
    static func askDelay(lastActivity: Date, now: Date) -> TimeInterval? {
        let delay = lastActivity.addingTimeInterval(askAfter).timeIntervalSince(now)
        return delay > 0 ? delay : nil
    }

    /// When the night is over if nothing more happens.
    static func deadline(lastActivity: Date) -> Date {
        lastActivity.addingTimeInterval(endAfter)
    }

    static func isOver(lastActivity: Date, now: Date) -> Bool {
        now >= deadline(lastActivity: lastActivity)
    }

    static func endTime(lastActivity: Date) -> Date {
        lastActivity.addingTimeInterval(tail)
    }

    static func answer(categoryId category: String, actionId: String) -> Answer? {
        guard category == categoryId else { return nil }
        switch actionId {
        case stillOutAction: return .stillOut
        case endAction: return .end
        case UNNotificationDefaultActionIdentifier: return .open
        default: return nil
        }
    }

    /// "I'm still out" answers in the background; ending opens the app, so the night
    /// reaches the server and friends right away.
    static func category() -> UNNotificationCategory {
        UNNotificationCategory(
            identifier: categoryId,
            actions: [
                UNNotificationAction(identifier: stillOutAction, title: "I'm still out", options: []),
                UNNotificationAction(identifier: endAction, title: "End night", options: [.foreground])
            ],
            intentIdentifiers: [], options: []
        )
    }

    static func notificationRequest(eventId: String, delay: TimeInterval) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Still out?"
        content.body = "Nothing logged for 2 hours. With no answer, your night ends on its own."
        content.sound = .default
        content.categoryIdentifier = categoryId
        content.userInfo = ["eventId": eventId]
        return UNNotificationRequest(
            identifier: notificationId, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
        )
    }

    // MARK: - Answers

    /// Set by AppState; the notification delegate calls it.
    @MainActor static var onAnswer: ((String, Answer) -> Void)?

    private static func answeredKey(_ eventId: String) -> String {
        "siptrack.idle-night.answered.\(eventId)"
    }

    static func answered(eventId: String) -> Date? {
        UserDefaults.standard.object(forKey: answeredKey(eventId)) as? Date
    }

    static func recordAnswer(eventId: String, at date: Date) {
        UserDefaults.standard.set(date, forKey: answeredKey(eventId))
    }
}
