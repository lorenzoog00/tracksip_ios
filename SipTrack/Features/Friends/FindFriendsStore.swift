import Foundation
import Observation

/// What the Friends screen shows that no other store keeps: the search and its results, the
/// people you might know, and the contacts check with its invites. It asks the services it
/// is given and never the network or the address book itself, so every rule here runs in a
/// test on fakes.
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

    /// The "From your contacts" side of the screen.
    nonisolated enum ContactsState: Equatable {
        /// The account has no verified number: the row asks for it.
        case needsPhone
        /// The row with its "Check" button. Nothing was read and nothing was asked.
        case ready
        /// Contacts are turned off for the app.
        case denied
        /// A check is out. What was on screen stays meanwhile.
        case checking(showing: ContactMatchResult?)
        case done(ContactMatchResult)
        /// The day's checks are spent and there is nothing to show.
        case limitReached
        /// The check failed and there is nothing to show: "Try again".
        case failed
    }

    private(set) var search: SearchState = .idle
    /// Friends of friends, as the server sent them. `FriendsLayout.suggestions` decides
    /// which of them show.
    private(set) var suggestions: [PersonSuggestion] = []

    private(set) var contacts: ContactsState = .needsPhone
    /// The contacts already invited from this account, by contact id.
    private(set) var invitedIDs: Set<String> = []
    /// A saved check is showing, and the address book could not be read for the people to
    /// invite.
    private(set) var contactsReadFailed = false
    /// "Check again" failed and the list it was pressed under is still showing.
    private(set) var checkAgainFailed = false
    /// The day's checks are spent, and the list that was there is still showing.
    private(set) var checkAgainLimited = false

    /// Results take the place of the sections.
    var isSearching: Bool { search != .idle }

    /// The last check's answer, also while a new one is out.
    var contactResult: ContactMatchResult? {
        switch contacts {
        case .done(let result): return result
        case .checking(let showing): return showing
        case .needsPhone, .ready, .denied, .limitReached, .failed: return nil
        }
    }

    /// How long the search waits for the person to stop typing.
    private static let typingPause: Duration = .milliseconds(300)

    private let social: any SocialService
    private let contactsService: any ContactsService
    private let auth: any AuthService
    private let local: any FriendsLocalStore
    private let uid: () -> String?
    private let now: () -> Date
    private let pause: (Duration) async throws -> Void

    /// The address book as last read, kept for the invite list only.
    private var contactEntries: [ContactEntry] = []
    private var invitableContacts: [ContactEntry] = []

    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// Which query the screen is waiting for: an answer to an older one is dropped.
    @ObservationIgnored private var searchGeneration = 0
    /// The account everything here was loaded for.
    @ObservationIgnored private var owner: String?
    @ObservationIgnored private var suggestionsLoaded = false
    /// The check that is out, if any. Forgetting the contacts clears it, so its answer is
    /// dropped when it comes.
    @ObservationIgnored private var runningCheck: Int?
    @ObservationIgnored private var checkCount = 0
    /// When this number's last check began, whatever came of it. Opening the screen does
    /// not start another within the day; the buttons still do.
    @ObservationIgnored private var lastCheckAt: Date?
    @ObservationIgnored private var contactsTask: Task<Void, Never>?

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
        self.contacts = restingContacts
        auth.onPhoneNumberChange { [weak self] in
            self?.phoneNumberChanged()
        }
    }

    // MARK: - Opening the screen

    /// The screen came into view. Shows the saved contacts check, or makes one when the
    /// account has a number, contacts are allowed and none is saved; never asks for
    /// permission. Loads the people you might know, once per account.
    func appeared() async {
        let account = uid()
        if account != owner {
            startOver()
            owner = account
        }
        guard account != nil else { return }
        let suggesting = Task { [weak self] in
            guard let self, !self.suggestionsLoaded else { return }
            await self.loadSuggestions()
        }
        // In a task of its own, like the suggestions: the screen's task is cancelled when a
        // profile is pushed over it, and a check cancelled on its way is spent without an answer.
        let opening = Task { [weak self] in
            guard let self else { return }
            await self.openContacts()
        }
        await opening.value
        await suggesting.value
    }

    /// Signed out, or another account signed in: nothing of the last one stays.
    private func startOver() {
        searchTask?.cancel()
        searchTask = nil
        searchGeneration += 1
        search = .idle
        suggestions = []
        suggestionsLoaded = false
        forgetContacts()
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
    /// It never checks contacts: that costs one of the day's two checks, and has its own
    /// button.
    func refresh() async {
        await loadSuggestions()
    }

    private func loadSuggestions() async {
        let account = uid()
        do {
            let found = try await social.suggestFriends()
            // Signed out or switched account meanwhile: these are someone else's.
            guard uid() == account else { return }
            suggestions = found
            suggestionsLoaded = true
        } catch {
            guard uid() == account else { return }
            suggestions = []
        }
    }

    // MARK: - Contacts

    /// "Check", and "Try again": asks for permission when it was never asked, then checks.
    /// Spends one of the day's two checks.
    func checkContacts() async {
        guard runningCheck == nil, let account = uid(), let phone = auth.phoneNumber else { return }
        switch contactsService.access {
        case .denied:
            contacts = .denied
            return
        case .notDetermined:
            let granted = await contactsService.requestAccess()
            // Signed out or changed number while the system asked.
            guard uid() == account, auth.phoneNumber == phone else { return }
            guard granted else {
                contacts = .denied
                return
            }
        case .allowed:
            break
        }
        await runCheck(account: account, phone: phone)
    }

    /// "Check again", under a list that is already showing. Always spends a check.
    func checkAgain() async {
        await checkContacts()
    }

    /// The number was added in the sheet: whatever was saved was for no number, or for
    /// another one.
    func phoneAdded() async {
        guard let account = uid() else { return }
        local.clearContactCheck(uid: account)
        await checkContacts()
    }

    /// The contacts to offer an invite, by name: they are not on Tracksip.
    func invitable() -> [ContactEntry] {
        invitableContacts
    }

    /// An invite to this contact went out. `account` is who started it: one that went out
    /// after the account changed marks nothing.
    func markInvited(_ entry: ContactEntry, by account: String) {
        guard account == uid() else { return }
        local.markInvited(contactID: entry.id, uid: account)
        invitedIDs.insert(entry.id)
    }

    /// What the row shows with nothing checked.
    private var restingContacts: ContactsState {
        guard auth.phoneNumber != nil else { return .needsPhone }
        return contactsService.access == .denied ? .denied : .ready
    }

    private func savedCheck() -> ContactMatchResult? {
        guard let account = uid(), let phone = auth.phoneNumber else { return nil }
        return local.contactCheck(uid: account, now: now(), currentPhone: phone)
    }

    private func openContacts() async {
        if savedCheck() == nil {
            // Nothing saved, so showing contacts may mean a new check. The number is read
            // again first: one changed on another phone would spend a check on the old
            // number and another on the new.
            let before = auth.phoneNumber
            await auth.refreshPhoneNumber()
            // Changed: `phoneNumberChanged` has taken over.
            guard auth.phoneNumber == before else { return }
            await showContacts(mayCheck: true)
        } else {
            // A saved check shows without waiting for the network, then the number is read.
            await showContacts(mayCheck: true)
            await auth.refreshPhoneNumber()
        }
    }

    /// Sets the row for the number, the permission and the saved check as they are now.
    /// With `mayCheck`, makes a check when contacts are allowed and none is saved.
    private func showContacts(mayCheck: Bool) async {
        guard runningCheck == nil else { return }
        guard let account = uid(), let phone = auth.phoneNumber else {
            forgetContacts()
            return
        }
        switch contactsService.access {
        case .denied:
            contacts = .denied
        case .notDetermined:
            // The row with its button: the system's prompt waits for a tap.
            contacts = .ready
        case .allowed:
            if let saved = local.contactCheck(uid: account, now: now(), currentPhone: phone) {
                if contacts != .done(saved) { contacts = .done(saved) }
                await loadEntriesForInvites(account: account, phone: phone)
            } else if mayCheck, mayCheckOnOpening {
                await runCheck(account: account, phone: phone)
            } else if contacts == .needsPhone || contacts == .denied {
                contacts = .ready
            }
        }
    }

    private var mayCheckOnOpening: Bool {
        guard let lastCheckAt else { return true }
        return now().timeIntervalSince(lastCheckAt) >= ContactMatchCache.validFor
    }

    private func runCheck(account: String, phone: String) async {
        guard runningCheck == nil else { return }
        checkCount += 1
        let check = checkCount
        runningCheck = check
        let before = contacts
        let showing = contactResult
        let checkedAt = now()
        lastCheckAt = checkedAt
        contacts = .checking(showing: showing)
        checkAgainFailed = false
        checkAgainLimited = false

        // True when the answer belongs to no one on screen: the contacts were forgotten
        // meanwhile (a changed number), or the account changed.
        func dropped() -> Bool {
            guard runningCheck == check else { return true }
            guard uid() != account || auth.phoneNumber != phone else { return false }
            runningCheck = nil
            contacts = before
            return true
        }

        do {
            let read = try await contactsService.loadEntries(ownPhone: phone)
            if dropped() { return }
            contactEntries = read
            contactsReadFailed = false
            let phones = ContactPhones.phonesToCheck(read, ownPhone: phone)
            if phones.isEmpty {
                // No numbers to ask about: a check is not spent on nothing.
                contacts = .done(ContactMatchResult(profiles: [], onTrackSip: []))
            } else {
                let result = try await social.matchContacts(phones: phones)
                if dropped() { return }
                local.saveContactCheck(result, uid: account, phone: phone, now: checkedAt)
                contacts = .done(result)
            }
        } catch SocialServiceError.contactCheckLimit {
            if dropped() { return }
            // Never an empty section: the saved check, else what was showing, else say so.
            if let saved = local.contactCheck(uid: account, now: now(), currentPhone: phone) {
                contacts = .done(saved)
                checkAgainLimited = true
            } else if let showing {
                contacts = .done(showing)
                checkAgainLimited = true
            } else {
                contacts = .limitReached
            }
        } catch {
            if dropped() { return }
            if let showing {
                // A failed "Check again" keeps the list it was pressed under.
                contacts = .done(showing)
                checkAgainFailed = true
            } else {
                contacts = .failed
            }
        }
        runningCheck = nil
        rebuildInvitable()
    }

    /// Reads the address book for the invite list when a saved check is showing. No server
    /// call. A failed read keeps the saved check and says so.
    private func loadEntriesForInvites(account: String, phone: String) async {
        if contactEntries.isEmpty {
            do {
                let read = try await contactsService.loadEntries(ownPhone: phone)
                guard uid() == account, auth.phoneNumber == phone else { return }
                contactEntries = read
                contactsReadFailed = false
            } catch {
                guard uid() == account, auth.phoneNumber == phone else { return }
                contactsReadFailed = true
            }
        }
        rebuildInvitable()
    }

    private func rebuildInvitable() {
        guard let result = contactResult, let account = uid(), let phone = auth.phoneNumber else {
            invitableContacts = []
            return
        }
        invitableContacts = ContactPhones.invitable(contactEntries, onTrackSip: result.onTrackSip, ownPhone: phone)
        invitedIDs = local.invitedContactIDs(uid: account, now: now())
    }

    /// No number, or a different one, or another account: nothing read from contacts for
    /// the old one stays in memory or on screen.
    private func forgetContacts() {
        runningCheck = nil
        lastCheckAt = nil
        contactEntries = []
        invitableContacts = []
        invitedIDs = []
        contactsReadFailed = false
        checkAgainFailed = false
        checkAgainLimited = false
        contacts = restingContacts
    }

    /// The number was added, changed or removed, here or on another phone. A new number
    /// shows its own saved check if it has one; it never spends a check by itself.
    private func phoneNumberChanged() {
        forgetContacts()
        contactsTask = Task { [weak self] in
            guard let self else { return }
            await self.showContacts(mayCheck: false)
        }
    }

    // MARK: - For tests

    /// Returns once the search that is running, and what a changed number started, have
    /// finished.
    func waitUntilIdle() async {
        await searchTask?.value
        await contactsTask?.value
    }
}
