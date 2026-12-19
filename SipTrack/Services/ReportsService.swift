import Foundation
import UserNotifications

/// What the night report, the recovery brief and the morning plan ask of the outside: the
/// server that writes them and the notifications that say they are ready.
@MainActor
protocol ReportsService {
    /// Sends the night up first, so the report is written from what this phone has.
    func pushNight(_ event: NightEvent) async throws
    func requestNightReport(eventId: String, data: [String: Any]) async throws
    /// The night's report once the server has written it, else nil.
    func nightReport(eventId: String) async -> String?
    func requestRecoveryBrief(eventId: String, data: [String: Any]) async throws
    func recoveryBrief(eventId: String) async -> String?
    func requestMorningPlan(eventId: String, payload: [String: Any]) async throws -> MorningCheckIn.Response
    func morningPlan(eventId: String) async -> MorningRecord?
    /// This account's plans made since `since`, for a phone that doesn't have them yet.
    func morningPlans(uid: String, since: Date) async -> [MorningRecord]
    func notify(_ request: UNNotificationRequest)
    /// Takes these notifications away, queued or already delivered.
    func removeNotifications(_ ids: [String])
    /// Every notification queued or delivered whose id starts with `prefix`.
    func notificationIds(prefix: String) async -> [String]
}

/// `ReportsService` over `FirebaseManager` and the notification center.
struct FirebaseReportsService: ReportsService {
    private var firebase: FirebaseManager { .shared }
    private var center: UNUserNotificationCenter { .current() }

    func pushNight(_ event: NightEvent) async throws { try await firebase.pushEvent(event) }

    func requestNightReport(eventId: String, data: [String: Any]) async throws {
        try await firebase.requestAiReport(eventId: eventId, data: data)
    }

    func nightReport(eventId: String) async -> String? { await firebase.fetchAiReport(eventId: eventId) }

    func requestRecoveryBrief(eventId: String, data: [String: Any]) async throws {
        try await firebase.requestRecoveryBrief(eventId: eventId, data: data)
    }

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

    func notificationIds(prefix: String) async -> [String] {
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        return (pending + delivered).filter { $0.hasPrefix(prefix) }
    }
}
