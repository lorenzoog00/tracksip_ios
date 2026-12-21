import Foundation

/// A failure the Friends screen answers in its own words rather than with the server's.
nonisolated enum SocialServiceError: Error, Equatable {
    /// The account has used its two contact checks for the day.
    case contactCheckLimit
}

/// The server calls behind finding people, for what no store keeps: a search by username,
/// friends of friends, and which contact numbers belong to people on Tracksip.
@MainActor
protocol SocialService {
    /// By username prefix, at least two characters, at most 20 people.
    func searchUsers(query: String) async throws -> [FriendProfile]
    /// Friends of friends, most shared friends first, at most 20.
    func suggestFriends() async throws -> [PersonSuggestion]
    /// Spends one of the account's two checks a day. Throws
    /// `SocialServiceError.contactCheckLimit` when the server's daily limit is hit.
    func matchContacts(phones: [String]) async throws -> ContactMatchResult
}

/// `SocialService` over the callables in `FirebaseManager`, which do not change.
struct FirebaseSocialService: SocialService {
    /// Nonisolated, so a store can take it as a default argument.
    nonisolated init() {}

    func searchUsers(query: String) async throws -> [FriendProfile] {
        try await FirebaseManager.shared.searchUsers(query: query)
    }

    func suggestFriends() async throws -> [PersonSuggestion] {
        try await FirebaseManager.shared.suggestFriends()
    }

    /// Every other error is rethrown as it came.
    func matchContacts(phones: [String]) async throws -> ContactMatchResult {
        do {
            return try await FirebaseManager.shared.matchContacts(phones: phones)
        } catch let error where FirebaseManager.isContactCheckLimit(error) {
            throw SocialServiceError.contactCheckLimit
        }
    }
}
