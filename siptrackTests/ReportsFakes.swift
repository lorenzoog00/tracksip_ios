import Foundation
import UserNotifications
@testable import siptrack

/// A server and notification center that answer from what the test put in, and remember
/// what they were asked.
@MainActor
final class FakeReportsService: ReportsService {
    /// Thrown by every request when set.
    var failure: Error?
    var briefs: [String: String] = [:]
    var planResponse: MorningCheckIn.Response = (record: nil, pending: false, remaining: nil)
    var plans: [String: MorningRecord] = [:]
    var cloudPlans: [MorningRecord] = []
    var queuedIds: [String] = []

    private(set) var planRequests: [String] = []
    private(set) var removed: [String] = []
    private(set) var notified: [UNNotificationRequest] = []

    func recoveryBrief(eventId: String) async -> String? { briefs[eventId] }

    func requestMorningPlan(eventId: String, payload: [String: Any]) async throws -> MorningCheckIn.Response {
        planRequests.append(eventId)
        if let failure { throw failure }
        return planResponse
    }

    func morningPlan(eventId: String) async -> MorningRecord? { plans[eventId] }

    func morningPlans(uid: String, since: Date) async -> [MorningRecord] { cloudPlans }

    func notify(_ request: UNNotificationRequest) { notified.append(request) }

    func removeNotifications(_ ids: [String]) { removed += ids }

    func notificationIds(prefix: String) async -> [String] { queuedIds.filter { $0.hasPrefix(prefix) } }
}

/// Reports and plans kept in memory instead of the phone's files.
final class MemoryReportsStorage: ReportsStorage {
    var recoveries: [NightRecovery] = []
    var plans: [String: MorningRecord] = [:]
    /// Long before any night here, so none is seen from the start.
    var openedMoments: OpenedMoments? = OpenedMoments(since: .distantPast)

    func loadNightRecoveries() -> [NightRecovery] { recoveries }
    func saveNightRecoveries(_ recoveries: [NightRecovery]) { self.recoveries = recoveries }
    func loadMorningPlans() -> [String: MorningRecord] { plans }
    func saveMorningPlans(_ plans: [String: MorningRecord]) { self.plans = plans }
    func loadOpenedMoments() -> OpenedMoments? { openedMoments }
    func saveOpenedMoments(_ opened: OpenedMoments) { openedMoments = opened }
}
