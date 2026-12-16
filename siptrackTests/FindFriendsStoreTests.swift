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

    // MARK: - Contacts: what opening the screen does

    private static let diegoPhone = "+525500000001"
    private static let santiPhone = "+525500000002"
    private let diego = FriendsSamples.contact("c1", "Diego Ruiz", "+525500000001")
    private let santi = FriendsSamples.contact("c2", "Santi", "+525500000002")

    /// Diego is on Tracksip as @ana; Santi is not.
    private var matched: ContactMatchResult {
        ContactMatchResult(profiles: [FriendsSamples.saved(ana)], onTrackSip: [Self.diegoPhone])
    }

    private var earlier: ContactMatchResult {
        ContactMatchResult(profiles: [FriendsSamples.saved(andres)], onTrackSip: [Self.santiPhone])
    }

    /// An account with a verified number, contacts allowed, two contacts, and a server
    /// that finds one of them.
    private func withPhoneAndContacts() {
        auth.setPhoneNumber(Self.phone)
        contacts.access = .allowed
        contacts.entries = [diego, santi]
        social.matchResult = matched
    }

    /// A check saved on this phone, made now with the account's number unless told otherwise.
    private func save(_ result: ContactMatchResult, at date: Date? = nil, phone: String? = nil) {
        local.checks["me"] = FakeFriendsLocalStore.SavedCheck(
            result: result, uid: "me", phone: phone ?? Self.phone, at: date ?? world.now)
    }

    @Test func withoutAPhoneTheRowAsksForTheNumber() async {
        contacts.access = .allowed
        contacts.entries = [diego, santi]
        let store = makeEagerStore()
        await store.appeared()
        #expect(store.contacts == .needsPhone)
        #expect(social.matchCalls.isEmpty)
        #expect(contacts.loads.isEmpty)
        #expect(contacts.accessRequests == 0)
    }

    @Test func appearingNeverAsksForPermission() async {
        withPhoneAndContacts()
        contacts.access = .notDetermined
        let store = makeEagerStore()
        await store.appeared()
        // The row with its "Check" button: no prompt, no check spent, nothing read.
        #expect(store.contacts == .ready)
        #expect(contacts.accessRequests == 0)
        #expect(social.matchCalls.isEmpty)
        #expect(contacts.loads.isEmpty)
    }

    @Test func withPermissionRefusedItSaysContactsAreOff() async {
        withPhoneAndContacts()
        contacts.access = .denied
        let store = makeEagerStore()
        await store.appeared()
        #expect(store.contacts == .denied)
        #expect(social.matchCalls.isEmpty)
        #expect(contacts.accessRequests == 0)
    }

    @Test func aFreshSavedCheckSpendsNothing() async {
        withPhoneAndContacts()
        save(earlier, at: world.now.addingTimeInterval(-23 * 3600))
        let store = makeEagerStore()
        await store.appeared()
        #expect(store.contacts == .done(earlier))
        #expect(social.matchCalls.isEmpty)
        // The address book is still read, for the people to invite: no server call.
        #expect(contacts.loads == [Self.phone])
        #expect(store.invitable() == [diego])
    }

    @Test func withPermissionAndNothingSavedItChecks() async {
        withPhoneAndContacts()
        let store = makeEagerStore()
        await store.appeared()
        #expect(social.matchCalls == [[Self.diegoPhone, Self.santiPhone]])
        #expect(store.contacts == .done(matched))
    }

    @Test func aSavedCheckOlderThanADayChecksAgain() async {
        withPhoneAndContacts()
        save(earlier, at: world.now.addingTimeInterval(-25 * 3600))
        let store = makeEagerStore()
        await store.appeared()
        #expect(social.matchCalls.count == 1)
        #expect(store.contacts == .done(matched))
    }

    @Test func aSavedCheckMadeWithAnotherNumberChecksAgain() async {
        withPhoneAndContacts()
        save(earlier, phone: "+525599999999")
        let store = makeEagerStore()
        await store.appeared()
        #expect(social.matchCalls.count == 1)
        #expect(store.contacts == .done(matched))
    }

    /// A pushed profile makes the screen disappear, which cancels the task it opened in. The
    /// check is already at the server and counted against the day's two: its answer is kept.
    @Test func leavingTheScreenKeepsACheckThatIsOnItsWay() async {
        withPhoneAndContacts()
        social.holdsMatches = true
        let store = makeEagerStore()
        let appearing = Task { await store.appeared() }
        let checking = await settle { social.heldMatchCount == 1 }
        #expect(checking)

        appearing.cancel()
        social.releaseMatches()
        await appearing.value
        #expect(store.contacts == .done(matched))
        #expect(local.saves.count == 1)
    }

    /// While the new check is out, what was on screen stays.
    @Test func whileCheckingWhatWasOnScreenStays() async {
        withPhoneAndContacts()
        save(earlier)
        let store = makeEagerStore()
        await store.appeared()
        #expect(store.contacts == .done(earlier))

        // A day later the saved check has expired, and the screen is opened again.
        world.now = world.now.addingTimeInterval(25 * 3600)
        social.holdsMatches = true
        let appearing = Task { await store.appeared() }
        let checking = await settle { social.heldMatchCount == 1 }
        #expect(checking)
        #expect(store.contacts == .checking(showing: earlier))
        #expect(store.contactResult == earlier)

        social.releaseMatches()
        await appearing.value
        #expect(store.contacts == .done(matched))
    }

    @Test func suggestionsLoadOnceAcrossAppearances() async {
        social.suggestions = [suggestion(ana)]
        let store = makeEagerStore()
        await store.appeared()
        await store.appeared()
        #expect(social.suggestionCalls == 1)
        #expect(store.suggestions.map { $0.profile } == [ana])
    }

    // MARK: - Contacts: the buttons

    @Test func checkAsksPermissionThenChecks() async {
        withPhoneAndContacts()
        contacts.access = .notDetermined
        let store = makeEagerStore()
        await store.appeared()

        await store.checkContacts()
        #expect(contacts.accessRequests == 1)
        #expect(social.matchCalls.count == 1)
        #expect(store.contacts == .done(matched))
    }

    @Test func checkWithPermissionRefusedShowsDenied() async {
        withPhoneAndContacts()
        contacts.access = .notDetermined
        contacts.grantsAccess = false
        let store = makeEagerStore()
        await store.appeared()

        await store.checkContacts()
        #expect(contacts.accessRequests == 1)
        #expect(store.contacts == .denied)
        #expect(social.matchCalls.isEmpty)
    }

    @Test func refreshNeverChecksContacts() async {
        withPhoneAndContacts()
        let store = makeEagerStore()
        await store.appeared()
        #expect(social.matchCalls.count == 1)

        await store.refresh()
        #expect(social.matchCalls.count == 1)
        #expect(social.suggestionCalls == 2)
        #expect(store.contacts == .done(matched))
    }

    @Test func checkAgainAlwaysSpendsOne() async {
        withPhoneAndContacts()
        save(earlier)
        let store = makeEagerStore()
        await store.appeared()
        #expect(social.matchCalls.isEmpty)

        await store.checkAgain()
        #expect(social.matchCalls.count == 1)
        #expect(store.contacts == .done(matched))
    }

    @Test func noPhoneNumbersSkipsTheServer() async {
        withPhoneAndContacts()
        contacts.entries = []
        let store = makeEagerStore()
        await store.appeared()
        #expect(store.contacts == .done(ContactMatchResult(profiles: [], onTrackSip: [])))
        #expect(social.matchCalls.isEmpty)
        #expect(local.saves.isEmpty)
    }

    @Test func aSuccessfulCheckIsSavedForThisNumber() async {
        withPhoneAndContacts()
        let store = makeEagerStore()
        await store.appeared()
        #expect(local.saves == [FakeFriendsLocalStore.SavedCheck(
            result: matched, uid: "me", phone: Self.phone, at: world.now)])
    }

    @Test func phoneAddedClearsTheSavedCheckAndChecks() async {
        withPhoneAndContacts()
        save(earlier)
        let store = makeEagerStore()

        await store.phoneAdded()
        #expect(local.cleared == ["me"])
        #expect(social.matchCalls.count == 1)
        #expect(store.contacts == .done(matched))
    }

    // MARK: - Contacts: the daily limit and other failures

    @Test func limitWithASavedCheckShowsIt() async {
        withPhoneAndContacts()
        save(earlier)
        let store = makeEagerStore()
        await store.appeared()

        social.matchError = SocialServiceError.contactCheckLimit
        await store.checkAgain()
        #expect(social.matchCalls.count == 1)
        #expect(store.contacts == .done(earlier))
        // Not a failure, and not silent either: the list says the day's checks are spent.
        #expect(!store.checkAgainFailed)
        #expect(store.checkAgainLimited)
    }

    @Test func limitWithSomethingOnScreenKeepsIt() async {
        withPhoneAndContacts()
        save(earlier)
        let store = makeEagerStore()
        await store.appeared()
        #expect(store.contacts == .done(earlier))

        // The saved copy has expired; what is on screen has not gone anywhere.
        world.now = world.now.addingTimeInterval(25 * 3600)
        social.matchError = SocialServiceError.contactCheckLimit
        await store.checkAgain()
        #expect(store.contacts == .done(earlier))
        #expect(store.checkAgainLimited)
    }

    /// Nothing saved and nothing on screen: the screen says so, instead of an empty section.
    @Test func limitWithNothingSaysSo() async {
        withPhoneAndContacts()
        social.matchError = SocialServiceError.contactCheckLimit
        let store = makeEagerStore()
        await store.appeared()
        #expect(social.matchCalls.count == 1)
        #expect(store.contacts == .limitReached)
        // The section itself says so here; there is no list to say it under.
        #expect(!store.checkAgainLimited)
        #expect(store.invitable().isEmpty)
    }

    @Test func otherFailuresShowTryAgain() async {
        withPhoneAndContacts()
        social.matchError = FriendsTestError()
        let store = makeEagerStore()
        await store.appeared()
        #expect(store.contacts == .failed)

        // "Try again", with the network back.
        social.matchError = nil
        await store.checkContacts()
        #expect(store.contacts == .done(matched))
    }

    @Test func anAddressBookThatCannotBeReadShowsTryAgain() async {
        withPhoneAndContacts()
        contacts.loadError = FriendsTestError()
        let store = makeEagerStore()
        await store.appeared()
        #expect(store.contacts == .failed)
        #expect(social.matchCalls.isEmpty)
    }

    /// "Check again" that fails leaves the list it was pressed under, and says it failed.
    @Test func aFailedCheckAgainKeepsTheList() async {
        withPhoneAndContacts()
        let store = makeEagerStore()
        await store.appeared()
        #expect(store.contacts == .done(matched))

        social.matchError = FriendsTestError()
        await store.checkAgain()
        #expect(store.contacts == .done(matched))
        #expect(store.checkAgainFailed)
        #expect(!store.checkAgainLimited)

        social.matchError = nil
        await store.checkAgain()
        #expect(!store.checkAgainFailed)
    }

    // MARK: - Contacts: a number or an account that changes

    /// A number changed in Settings: nothing from the old one stays, and none of the
    /// day's checks is spent until the person asks.
    @Test func aChangedNumberForgetsTheOldCheckWithoutSpending() async {
        withPhoneAndContacts()
        let store = makeEagerStore()
        await store.appeared()
        #expect(store.contacts == .done(matched))

        auth.setPhoneNumber("+525599999999")
        await store.waitUntilIdle()
        #expect(store.contacts == .ready)
        #expect(store.invitable().isEmpty)
        #expect(social.matchCalls.count == 1)

        auth.setPhoneNumber(nil)
        await store.waitUntilIdle()
        #expect(store.contacts == .needsPhone)
    }

    /// The number changed while its check was out: the answer is for the old number.
    @Test func anAnswerForAnOldNumberIsDropped() async {
        withPhoneAndContacts()
        social.holdsMatches = true
        let store = makeEagerStore()
        let appearing = Task { await store.appeared() }
        let checking = await settle { social.heldMatchCount == 1 }
        #expect(checking)

        auth.setPhoneNumber("+525599999999")
        social.releaseMatches()
        await appearing.value
        await store.waitUntilIdle()
        #expect(store.contacts == .ready)
        #expect(local.saves.isEmpty)
    }

    /// A number changed on another phone is read before a check is spent on the old one.
    @Test func aNumberChangedOnAnotherPhoneIsReadBeforeChecking() async {
        withPhoneAndContacts()
        let store = makeEagerStore()
        auth.onRefresh = { [auth] in auth.setPhoneNumber("+525599999999") }
        await store.appeared()
        await store.waitUntilIdle()
        #expect(auth.refreshes == 1)
        #expect(social.matchCalls.isEmpty)
        #expect(store.contacts == .ready)
    }

    /// The store outlives a sign-out: the next account starts from nothing.
    @Test func anotherAccountStartsClean() async {
        withPhoneAndContacts()
        social.suggestions = [suggestion(ana)]
        social.searchResults["ana"] = [ana]
        let store = makeEagerStore()
        await store.appeared()
        store.queryChanged("ana")
        await store.waitUntilIdle()
        #expect(store.isSearching)

        world.uid = "someone-else"
        social.suggestions = [suggestion(andres)]
        await store.appeared()
        #expect(!store.isSearching)
        #expect(store.suggestions.map { $0.profile } == [andres])
        #expect(local.saves.map(\.uid) == ["me", "someone-else"])
    }

    // MARK: - Inviting

    @Test func theInviteListLeavesOutPeopleAlreadyOnTracksip() async {
        withPhoneAndContacts()
        let own = FriendsSamples.contact("c0", "Me", Self.phone)
        let zeta = FriendsSamples.contact("c3", "Álvaro", "+525500000003")
        contacts.entries = [santi, own, diego, zeta]
        let store = makeEagerStore()
        await store.appeared()
        // Diego is on Tracksip, and my own card is not someone to invite. By name.
        #expect(store.invitable() == [zeta, santi])
    }

    @Test func markInvitedRecordsAndShowsInvited() async {
        withPhoneAndContacts()
        local.invited["me"] = ["c9"]
        let store = makeEagerStore()
        await store.appeared()
        #expect(store.invitedIDs == ["c9"])

        store.markInvited(santi, by: "me")
        #expect(local.marks == [FakeFriendsLocalStore.Mark(contactID: "c2", uid: "me")])
        #expect(store.invitedIDs == ["c9", "c2"])
    }

    /// An invite that went out after the account changed marks nothing.
    @Test func anInviteFromAnotherAccountMarksNothing() async {
        withPhoneAndContacts()
        let store = makeEagerStore()
        await store.appeared()
        world.uid = "someone-else"
        store.markInvited(santi, by: "me")
        #expect(local.marks.isEmpty)
        #expect(store.invitedIDs.isEmpty)
    }
}
