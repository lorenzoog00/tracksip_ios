import Foundation

/// The writes that put this account on friends' screens, behind `SharedNightSync` and
/// `ProfileStatsPublisher`: the night friends see (`shared_nights/{uid}` and its ended
/// copies) and the stats card (`profile_stats/{uid}`). Each call is one try; `attempt`
/// runs one again for a few seconds while it throws.
@MainActor
protocol FriendsPublishing {
    /// False when `operation` still threw on its last try.
    func attempt(_ operation: () async throws -> Void) async -> Bool
    func writeSharedNight(_ night: SharedNight) async throws
    func deleteSharedNight(startedAt: Date?) async throws
    func writeEndedSharedNight(_ night: SharedNight) async throws
    func deleteEndedSharedNight(startedAt: Date) async throws
    /// When the signed-in account was created; nil signed out.
    func accountCreationDate() -> Date?
    func writeProfileStats(_ stats: ProfileStats, uid: String) async throws
    func deleteProfileStats(uid: String) async throws
}

/// `FriendsPublishing` over `FirebaseManager`.
struct FirebaseFriendsPublishing: FriendsPublishing {
    private var firebase: FirebaseManager { .shared }

    func attempt(_ operation: () async throws -> Void) async -> Bool { await firebase.attempt(operation, retries: 3) }
    func writeSharedNight(_ night: SharedNight) async throws { try await firebase.writeSharedNight(night) }
    func deleteSharedNight(startedAt: Date?) async throws { try await firebase.deleteSharedNight(startedAt: startedAt) }
    func writeEndedSharedNight(_ night: SharedNight) async throws { try await firebase.writeEndedSharedNight(night) }
    func deleteEndedSharedNight(startedAt: Date) async throws { try await firebase.deleteEndedSharedNight(startedAt: startedAt) }
    func accountCreationDate() -> Date? { firebase.accountCreationDate() }
    func writeProfileStats(_ stats: ProfileStats, uid: String) async throws { try await firebase.writeProfileStats(stats, uid: uid) }
    func deleteProfileStats(uid: String) async throws { try await firebase.deleteProfileStats(uid: uid) }
}
