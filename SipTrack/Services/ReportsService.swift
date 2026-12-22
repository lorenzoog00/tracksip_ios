import Foundation
import UserNotifications

/// What the morning plan asks of the outside: the server that writes it and the
/// notifications that invite the check-in. Also reads the old recovery briefs.
@MainActor
protocol ReportsService {
    /// A night's old recovery brief once the server has written it, else nil.
    func recoveryBrief(eventId: String) async -> String?
    func requestMorningPlan(eventId: String, payload: [String: Any]) async throws -> MorningCheckIn.Response
    func morningPlan(eventId: String) async -> MorningRecord?
    /// This account's plans made since `since`, for a phone that doesn't have them yet.
    func morningPlans(uid: String, since: Date) async -> [MorningRecord]
    func notify(_ request: UNNotificationRequest)
    /// Takes these notifications away, queued or already delivered.
    func removeNotifications(_ ids: [String])
    /// Every notification queued or delivered whose id starts with one of `prefixes`.
    func notificationIds(prefixes: [String]) async -> [String]
}

/// `ReportsService` over `FirebaseManager` and the notification center.
struct FirebaseReportsService: ReportsService {
    private var firebase: FirebaseManager { .shared }
    private var center: UNUserNotificationCenter { .current() }

    func recoveryBrief(eventId: String) async -> String? { await firebase.fetchRecoveryBrief(eventId: eventId) }

    func requestMorningPlan(eventId: String, payload: [String: Any]) async throws -> MorningCheckIn.Response {
        try await firebase.requestMorningPlan(eventId: eventId, payload: payload)
    }

    func morningPlan(eventId: String) async -> MorningRecord? { await firebase.fetchMorningPlan(eventId: eventId) }

    func morningPlans(uid: String, since: Date) async -> [MorningRecord] {
        await firebase.pullMorningPlans(uid: uid, since: since)
    }

    func notify(_ request: UNNotificationRequest) { center.add(request) }

    func removeNotifications(_ ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func notificationIds(prefixes: [String]) async -> [String] {
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        return (pending + delivered).filter { id in prefixes.contains { id.hasPrefix($0) } }
    }
}
