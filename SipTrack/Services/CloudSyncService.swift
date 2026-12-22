import Foundation

/// The account's copy of this phone's data, behind `CloudSync`: the pull of everything at once,
/// and the writes the stores and "Retry" send. `attempt` runs one write again a few times while it throws.
@MainActor
protocol CloudSyncService {
    func pullUserData() async -> FirebaseManager.PulledData
    /// False when `operation` still threw on its last try.
    func attempt(_ operation: () async throws -> Void) async -> Bool
    func pushEvent(_ event: NightEvent, logs: CloudNightLogs) async throws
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

/// `CloudSyncService` over `FirebaseManager`.
struct FirebaseCloudSync: CloudSyncService {
    private var firebase: FirebaseManager { .shared }

    func pullUserData() async -> FirebaseManager.PulledData { await firebase.pullUserData() }
    func attempt(_ operation: () async throws -> Void) async -> Bool { await firebase.attempt(operation) }
    func pushEvent(_ event: NightEvent, logs: CloudNightLogs) async throws { try await firebase.pushEvent(event, logs: logs) }
    func pushEntry(_ entry: DrinkEntry) async throws { try await firebase.pushEntry(entry) }
    func deleteEvent(_ id: String) async throws { try await firebase.deleteEvent(id) }
    func deleteEntry(_ id: String) async throws { try await firebase.deleteEntry(id) }
    func pushDrinkType(_ type: DrinkType) async throws { try await firebase.pushDrinkType(type) }
    func deleteDrinkType(_ id: String) async throws { try await firebase.deleteDrinkType(id) }
    func pushChallenge(_ challenge: Challenge) async throws { try await firebase.pushChallenge(challenge) }
    func deleteChallenge(_ id: String) async throws { try await firebase.deleteChallenge(id) }
    func pushProfile(_ profile: UserProfile, explicitShareStats: Bool) async throws {
        try await firebase.pushProfile(profile, explicitShareStats: explicitShareStats)
    }
    func deleteCoachReport(reportId: String) async throws { try await firebase.deleteCoachReport(reportId: reportId) }
}
