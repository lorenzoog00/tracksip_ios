import Foundation
import Observation

/// Where the goals are kept on this phone.
@MainActor
protocol ChallengeStorage: AnyObject {
    func saveChallenges(_ challenges: [Challenge])
}

extension DataStore: ChallengeStorage {}

/// The goals: adding, deleting, and the account's copies coming down. Moved out of
/// `AppState`, which still loads them and forwards them for Nights.
@MainActor
@Observable
final class ChallengesStore {
    var challenges: [Challenge] = []

    /// A goal added or deleted here, on its way to the account. Connected by `AppState`.
    @ObservationIgnored var onAdd: (Challenge) -> Void = { _ in }
    @ObservationIgnored var onDelete: (String) -> Void = { _ in }

    @ObservationIgnored private let storage: any ChallengeStorage

    init(storage: any ChallengeStorage) {
        self.storage = storage
    }

    func add(_ challenge: Challenge) {
        challenges.append(challenge)
        storage.saveChallenges(challenges)
        onAdd(challenge)
    }

    func delete(_ id: String) {
        challenges.removeAll { $0.id == id }
        storage.saveChallenges(challenges)
        onDelete(id)
    }

    /// Only the account's goals this phone lacks are added.
    func mergeCloud(_ cloud: [Challenge]) {
        let localChallengeIds = Set(challenges.map { $0.id })
        let newChallenges = cloud.filter { !localChallengeIds.contains($0.id) }
        if !newChallenges.isEmpty {
            challenges.append(contentsOf: newChallenges)
            storage.saveChallenges(challenges)
        }
    }
}
