//
//  FindFriendsStoreTests.swift
//  siptrackTests
//

import Foundation
import Testing
@testable import siptrack

/// The state behind the Friends screen, on fake services: the search, the suggestions, and
/// when a contacts check is spent.
@MainActor
struct FindFriendsStoreTests {
    /// What the store reads through its closures, changed by a test as it goes.
    private final class World {
        var uid: String? = "me"
        var now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private static let phone = "+525512345678"

    private let social = FakeSocialService()
    private let contacts = FakeContactsService()
    private let auth = FakeAuthService()
    private let local = FakeFriendsLocalStore()
    private let gate = PauseGate()
    private let world = World()

    private let ana = FriendsSamples.profile("ana")
    private let andres = FriendsSamples.profile("andres")

    /// A store whose pause before a search waits for `gate.release()`.
    private func makeStore() -> FindFriendsStore {
        let gate = self.gate
        let world = self.world
        return FindFriendsStore(
            social: social, contacts: contacts, auth: auth, local: local,
            uid: { world.uid },
            now: { world.now },
            pause: { try await gate.pause($0) }
        )
    }

    /// A store that searches as soon as it is asked.
    private func makeEagerStore() -> FindFriendsStore {
        gate.holds = false
        return makeStore()
    }

    private func suggestion(_ profile: FriendProfile) -> PersonSuggestion {
        PersonSuggestion(profile: profile, reason: .mutualFriends(count: 1, via: nil))
    }

    // MARK: - Search

    @Test func shortQueryClearsWithoutCallingTheServer() async {
        let store = makeEagerStore()
        store.queryChanged("@a")
        await store.waitUntilIdle()
        #expect(store.search == .idle)
        #expect(!store.isSearching)
        #expect(social.searches.isEmpty)
    }

    @Test func queryStripsTheAtSignAndSearches() async {
        social.searchResults["ana"] = [ana]
        let store = makeEagerStore()
        store.queryChanged("@ana")
        #expect(store.search == .searching)
        #expect(store.isSearching)
        await store.waitUntilIdle()
        #expect(social.searches == ["ana"])
        #expect(store.search == .results([ana]))
        // The pause that lets the person finish typing.
        #expect(gate.asked == [.milliseconds(300)])
    }

    @Test func clearingTheFieldGoesBackToTheSections() async {
        social.searchResults["ana"] = [ana]
        let store = makeEagerStore()
        store.queryChanged("ana")
        await store.waitUntilIdle()
        store.queryChanged("")
        #expect(store.search == .idle)
        await store.waitUntilIdle()
        #expect(store.search == .idle)
        #expect(social.searches == ["ana"])
    }

    @Test func noResultsCarriesTheQuery() async {
        let store = makeEagerStore()
        store.queryChanged("ana")
        await store.waitUntilIdle()
        #expect(store.search == .empty(query: "ana"))
    }

    @Test func searchFailureCarriesTheMessage() async {
        social.searchError = FriendsTestError(message: "boom")
        let store = makeEagerStore()
        store.queryChanged("ana")
        await store.waitUntilIdle()
        #expect(store.search == .failed(message: "boom"))
    }

    /// A cancelled call to the server can still answer. Its answer is for a query nobody
    /// is looking at any more.
    @Test func aLateAnswerDoesNotReplaceANewerOne() async {
        social.heldQueries = ["an"]
        social.searchResults = ["an": [ana, andres], "ana": [ana]]
        let store = makeEagerStore()

        store.queryChanged("an")
        let reachedTheServer = await settle { social.heldSearchCount == 1 }
        #expect(reachedTheServer)

        store.queryChanged("ana")
        await store.waitUntilIdle()
        #expect(store.search == .results([ana]))

        social.releaseSearches()
        let bothAnswered = await settle { social.finishedSearches == 2 }
        #expect(bothAnswered)
        #expect(store.search == .results([ana]))
    }

    @Test func typingWithinThePauseSearchesOnce() async {
        social.searchResults["ana"] = [ana]
        let store = makeStore()

        store.queryChanged("an")
        store.queryChanged("ana")
        let bothPaused = await settle { gate.waitingCount == 2 }
        #expect(bothPaused)
        #expect(social.searches.isEmpty)

        gate.release()
        await store.waitUntilIdle()
        await settle()
        #expect(social.searches == ["ana"])
        #expect(store.search == .results([ana]))
    }

    /// Results stay on screen while the next letters are searched, as before: no flash of
    /// the loading indicator between them.
    @Test func resultsStayWhileANewQueryIsSearched() async {
        social.searchResults = ["an": [ana, andres], "ana": [ana]]
        let store = makeEagerStore()
        store.queryChanged("an")
        await store.waitUntilIdle()
        #expect(store.search == .results([ana, andres]))

        store.queryChanged("ana")
        #expect(store.search == .results([ana, andres]))
        await store.waitUntilIdle()
        #expect(store.search == .results([ana]))
    }

    // MARK: - Suggestions

    @Test func refreshLoadsSuggestions() async {
        social.suggestions = [suggestion(ana), suggestion(andres)]
        let store = makeEagerStore()
        await store.refresh()
        #expect(store.suggestions.map { $0.profile } == [ana, andres])
        #expect(social.suggestionCalls == 1)
    }

    @Test func refreshFailureLeavesThemEmpty() async {
        social.suggestions = [suggestion(ana)]
        let store = makeEagerStore()
        await store.refresh()
        #expect(store.suggestions.count == 1)

        social.suggestionsError = FriendsTestError()
        await store.refresh()
        #expect(store.suggestions.isEmpty)
    }
}
