import Foundation
import Observation

/// The two reads a profile makes from outside this feature: someone's public card and, for
/// a friend, their stats. `AppContainer` builds the real ones over the server; the profile's
/// content is drawn from plain values, so a picture of it needs none.
@MainActor
@Observable
final class FriendProfileReads {
    /// Their `public_profiles` card; nil when there is none.
    let publicProfile: @Sendable (String) async throws -> FriendProfile?
    /// Their stats; nil when there are none, or when I may not read them (not friends).
    let stats: @Sendable (String) async throws -> ProfileStats?

    init(publicProfile: @escaping @Sendable (String) async throws -> FriendProfile?,
         stats: @escaping @Sendable (String) async throws -> ProfileStats?) {
        self.publicProfile = publicProfile
        self.stats = stats
    }
}
