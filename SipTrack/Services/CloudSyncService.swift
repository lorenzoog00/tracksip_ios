import Foundation

/// The account's copy of this phone's data, behind `CloudSync`: the pull of everything at once,
/// and the writes the stores and "Retry" send. `attempt` runs one write again a few times while it throws.
@MainActor
protocol CloudSyncService {
    func pullUserData() async -> FirebaseManager.PulledData
    /// False when `operation` still threw on its last try.
    func attempt(_ operation: () async throws -> Void) async -> Bool
    func pushEvent(_ event: NightEvent) async throws
    func pushEntry(_ entry: DrinkEntry) async throws
    func deleteEvent(_ id: String) async throws
    func deleteEntry(_ id: String) async throws
    func pushDrinkType(_ type: DrinkType) async throws
    func deleteDrinkType(_ id: String) async throws
    func pushChallenge(_ challenge: Challenge) async throws
    func deleteChallenge(_ id: String) async throws
    func pushProfile(_ profile: UserProfile, explicitShareStats: Bool) async throws
    func deleteCoachReport(reportId: String) async throws
}

/// `CloudSyncService` and `FriendsPublishing` over `FirebaseManager`'s own methods. A method with
/// a defaulted parameter meets no requirement, hence these two: 3 tries, incognito left as it is.
extension FirebaseManager: CloudSyncService, FriendsPublishing {
    func attempt(_ operation: () async throws -> Void) async -> Bool { await attempt(operation, retries: 3) }
    func pushEvent(_ event: NightEvent) async throws { try await pushEvent(event, explicitIncognito: false) }
}
