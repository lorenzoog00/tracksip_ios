import Foundation
import UserNotifications
@testable import siptrack

/// A server and notification center that answer from what the test put in, and remember
/// what they were asked.
@MainActor
final class FakeReportsService: ReportsService {
    /// Thrown by every request when set.
    var failure: Error?
    var nightReports: [String: String] = [:]
    var briefs: [String: String] = [:]
    var planResponse: MorningCheckIn.Response = (record: nil, pending: false, remaining: nil)
    var plans: [String: MorningRecord] = [:]
    var cloudPlans: [MorningRecord] = []
    var queuedIds: [String] = []

    private(set) var pushed: [String] = []
    private(set) var reportRequests: [String: [String: Any]] = [:]
    private(set) var briefRequests: [String: [String: Any]] = [:]
    private(set) var planRequests: [String] = []
    private(set) var notified: [String] = []
    private(set) var removed: [String] = []

    func pushNight(_ event: NightEvent) async throws {
        if let failure { throw failure }
        pushed.append(event.id)
    }

    func requestNightReport(eventId: String, data: [String: Any]) async throws {
        if let failure { throw failure }
        reportRequests[eventId] = data
    }

    func nightReport(eventId: String) async -> String? { nightReports[eventId] }

    func requestRecoveryBrief(eventId: String, data: [String: Any]) async throws {
        if let failure { throw failure }
        briefRequests[eventId] = data
    }

    func recoveryBrief(eventId: String) async -> String? { briefs[eventId] }

    func requestMorningPlan(eventId: String, payload: [String: Any]) async throws -> MorningCheckIn.Response {
        planRequests.append(eventId)
        if let failure { throw failure }
        return planResponse
    }

    func morningPlan(eventId: String) async -> MorningRecord? { plans[eventId] }

    func morningPlans(uid: String, since: Date) async -> [MorningRecord] { cloudPlans }

    func notify(_ request: UNNotificationRequest) { notified.append(request.identifier) }

    func removeNotifications(_ ids: [String]) { removed += ids }

    func notificationIds(prefix: String) async -> [String] { queuedIds.filter { $0.hasPrefix(prefix) } }
}

/// Reports and plans kept in memory instead of the phone's files.
final class MemoryReportsStorage: ReportsStorage {
    var recoveries: [NightRecovery] = []
    var plans: [String: MorningRecord] = [:]
    private(set) var saves = 0

    func loadNightRecoveries() -> [NightRecovery] { recoveries }
    func saveNightRecoveries(_ recoveries: [NightRecovery]) { self.recoveries = recoveries; saves += 1 }
    func loadMorningPlans() -> [String: MorningRecord] { plans }
    func saveMorningPlans(_ plans: [String: MorningRecord]) { self.plans = plans; saves += 1 }
}
