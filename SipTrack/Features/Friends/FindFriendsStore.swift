import Foundation
import Observation

/// What the Friends screen shows that no other store keeps: the search and its results, and
/// the people you might know. It asks the services it is given and never the network
/// itself, so every rule here runs in a test on fakes.
///
/// Who my friends are, and the requests, stay in `FriendsStore`.
@MainActor
@Observable
final class FindFriendsStore {
    /// The search field's side of the screen.
    nonisolated enum SearchState: Equatable {
        /// Under two characters: the screen shows its sections.
        case idle
        case searching
        case results([FriendProfile])
        /// Nobody found for this query.
        case empty(query: String)
        case failed(message: String)
    }

    private(set) var search: SearchState = .idle
    /// Friends of friends, as the server sent them. `FriendsLayout.suggestions` decides
    /// which of them show.
    private(set) var suggestions: [PersonSuggestion] = []

    /// Results take the place of the sections.
    var isSearching: Bool { search != .idle }

    /// How long the search waits for the person to stop typing.
    private static let typingPause: Duration = .milliseconds(300)

    private let social: any SocialService
    private let contactsService: any ContactsService
    private let auth: any AuthService
    private let local: any FriendsLocalStore
    private let uid: () -> String?
    private let now: () -> Date
    private let pause: (Duration) async throws -> Void

    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// Which query the screen is waiting for: an answer to an older one is dropped.
    @ObservationIgnored private var searchGeneration = 0

    /// - Parameters:
    ///   - uid: The signed-in account, read each time it matters.
    ///   - pause: Waits before a search goes out. Tests pass their own, so none of them
    ///     waits for a clock.
    init(social: any SocialService, contacts: any ContactsService, auth: any AuthService,
         local: any FriendsLocalStore, uid: @escaping () -> String?,
         now: @escaping () -> Date = Date.init,
         pause: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.social = social
        self.contactsService = contacts
        self.auth = auth
        self.local = local
        self.uid = uid
        self.now = now
        self.pause = pause
    }

    // MARK: - Search

    /// The search field changed. Under two characters (not counting a leading "@") the
    /// search clears; otherwise it goes out once the person has stopped typing for a
    /// moment, and only the latest query's answer is kept.
    func queryChanged(_ raw: String) {
        searchTask?.cancel()
        searchTask = nil
        searchGeneration += 1
        let generation = searchGeneration
        guard let query = FriendsLayout.strippedQuery(raw) else {
            search = .idle
            return
        }
        // Results already on screen stay until the new ones arrive.
        if case .results = search {} else { search = .searching }
        searchTask = Task { [weak self] in
            guard let self else { return }
            await self.runSearch(query, generation: generation)
        }
    }

    private func runSearch(_ query: String, generation: Int) async {
        do {
            try await pause(Self.typingPause)
        } catch {
            return
        }
        // Cancelling stops the pause. A call already at the server can still answer, so
        // the generation is what decides.
        guard !Task.isCancelled, generation == searchGeneration else { return }
        do {
            let found = try await social.searchUsers(query: query)
            guard generation == searchGeneration else { return }
            search = found.isEmpty ? .empty(query: query) : .results(found)
        } catch {
            guard generation == searchGeneration else { return }
            search = .failed(message: error.localizedDescription)
        }
    }

    // MARK: - Suggestions

    /// Pull to refresh: loads the people you might know again. A failure leaves the list
    /// empty and says nothing: suggestions are a nicety, and the search still works.
    func refresh() async {
        let account = uid()
        let found = (try? await social.suggestFriends()) ?? []
        // Signed out or switched account meanwhile: these are someone else's.
        guard uid() == account else { return }
        suggestions = found
    }

    // MARK: - For tests

    /// Returns once the search that is running has finished.
    func waitUntilIdle() async {
        await searchTask?.value
    }
}
