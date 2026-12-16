//
//  FriendsFakes.swift
//  siptrackTests
//

import Foundation
@testable import siptrack

// Stand-ins for the services behind the Friends screen. Each records what it was asked and
// answers what the test set, so the store and the screens run without Firebase, without an
// address book and without UserDefaults.

/// An error whose message a test can read back.
struct FriendsTestError: LocalizedError, Equatable {
    var message = "boom"

    var errorDescription: String? { message }
}

/// People and contacts for the tests.
enum FriendsSamples {
    static func profile(_ username: String, name: String? = nil, color: String = "") -> FriendProfile {
        FriendProfile(uid: "uid-\(username)", username: username, photoURL: nil, avatarColor: color, name: name)
    }

    static func saved(_ profile: FriendProfile) -> FriendProfileSnapshot {
        FriendProfileSnapshot(uid: profile.uid, username: profile.username, photoURL: profile.photoURL,
                              avatarColor: profile.avatarColor, name: profile.name)
    }

    static func contact(_ id: String, _ name: String, _ phone: String) -> ContactEntry {
        ContactEntry(id: id, name: name, phones: [phone])
    }
}

@MainActor
final class FakeSocialService: SocialService {
    /// Every query that reached the server, in order.
    private(set) var searches: [String] = []
    /// Searches that have answered or thrown.
    private(set) var finishedSearches = 0
    /// The answer for each query; a query not listed finds no one.
    var searchResults: [String: [FriendProfile]] = [:]
    var searchError: Error?
    /// Queries whose answer waits for `releaseSearches()`.
    var heldQueries: Set<String> = []
    private var held: [CheckedContinuation<Void, Never>] = []

    private(set) var suggestionCalls = 0
    var suggestions: [PersonSuggestion] = []
    var suggestionsError: Error?

    /// The numbers of every contacts check, in order.
    private(set) var matchCalls: [[String]] = []
    var matchResult = ContactMatchResult(profiles: [], onTrackSip: [])
    var matchError: Error?
    /// Keeps each contacts check out until `releaseMatches()`.
    var holdsMatches = false
    private var heldMatches: [CheckedContinuation<Void, Never>] = []

    /// Searches waiting to be released.
    var heldSearchCount: Int { held.count }
    /// Contacts checks waiting to be released.
    var heldMatchCount: Int { heldMatches.count }

    func releaseMatches() {
        let waiting = heldMatches
        heldMatches = []
        waiting.forEach { $0.resume() }
    }

    func releaseSearches() {
        let waiting = held
        held = []
        waiting.forEach { $0.resume() }
    }

    func searchUsers(query: String) async throws -> [FriendProfile] {
        searches.append(query)
        if heldQueries.contains(query) {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                held.append(continuation)
            }
        }
        finishedSearches += 1
        if let searchError { throw searchError }
        return searchResults[query] ?? []
    }

    func suggestFriends() async throws -> [PersonSuggestion] {
        suggestionCalls += 1
        if let suggestionsError { throw suggestionsError }
        return suggestions
    }

    func matchContacts(phones: [String]) async throws -> ContactMatchResult {
        matchCalls.append(phones)
        if holdsMatches {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                heldMatches.append(continuation)
            }
            // As a real request does when the task it runs in is cancelled.
            if Task.isCancelled { throw CancellationError() }
        }
        if let matchError { throw matchError }
        return matchResult
    }
}

@MainActor
final class FakeContactsService: ContactsService {
    var access: ContactsAccess = .allowed
    /// What the person answers to the system's prompt.
    var grantsAccess = true
    private(set) var accessRequests = 0
    var entries: [ContactEntry] = []
    var loadError: Error?
    /// The own number each read was made for.
    private(set) var loads: [String] = []

    func requestAccess() async -> Bool {
        accessRequests += 1
        access = grantsAccess ? .allowed : .denied
        return grantsAccess
    }

    func loadEntries(ownPhone: String) async throws -> [ContactEntry] {
        loads.append(ownPhone)
        if let loadError { throw loadError }
        return entries
    }
}

@MainActor
final class FakeAuthService: AuthService {
    private(set) var phoneNumber: String?
    private(set) var refreshes = 0
    /// Runs inside each refresh: a test changes the number here to play one changed on
    /// another phone.
    var onRefresh: (() -> Void)?
    private var handler: (() -> Void)?

    init(phoneNumber: String? = nil) {
        self.phoneNumber = phoneNumber
    }

    func refreshPhoneNumber() async {
        refreshes += 1
        onRefresh?()
    }

    func onPhoneNumberChange(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    /// Changes the number and tells the listener, as a real change does.
    func setPhoneNumber(_ number: String?) {
        guard number != phoneNumber else { return }
        phoneNumber = number
        handler?()
    }
}

@MainActor
final class FakeFriendsLocalStore: FriendsLocalStore {
    struct SavedCheck: Equatable {
        var result: ContactMatchResult
        var uid: String
        var phone: String
        var at: Date
    }

    struct Mark: Equatable {
        var contactID: String
        var uid: String
    }

    /// The check each account has saved.
    var checks: [String: SavedCheck] = [:]
    /// Every save, in order.
    private(set) var saves: [SavedCheck] = []
    /// The accounts whose saved check was cleared, in order.
    private(set) var cleared: [String] = []
    /// The contacts each account has invited.
    var invited: [String: Set<String>] = [:]
    private(set) var marks: [Mark] = []

    func contactCheck(uid: String, now: Date, currentPhone: String?) -> ContactMatchResult? {
        guard let check = checks[uid], check.phone == currentPhone else { return nil }
        let age = now.timeIntervalSince(check.at)
        guard age >= 0, age < ContactMatchCache.validFor else { return nil }
        return check.result
    }

    func saveContactCheck(_ result: ContactMatchResult, uid: String, phone: String, now: Date) {
        let check = SavedCheck(result: result, uid: uid, phone: phone, at: now)
        checks[uid] = check
        saves.append(check)
    }

    func clearContactCheck(uid: String) {
        checks[uid] = nil
        cleared.append(uid)
    }

    func invitedContactIDs(uid: String, now: Date) -> Set<String> {
        invited[uid] ?? []
    }

    func markInvited(contactID: String, uid: String) {
        invited[uid, default: []].insert(contactID)
        marks.append(Mark(contactID: contactID, uid: uid))
    }
}

/// Stands in for `FriendsStore` where a row's button acts.
@MainActor
final class FakeFriendActing: FriendActing {
    enum Call: Equatable {
        case sendRequest(String)
        case respond(String, accept: Bool)
        case cancelRequest(String)
        case unblock(String)
    }

    var states: [String: PendingFriendActions.RowState] = [:]
    private(set) var calls: [Call] = []
    var error: Error?

    func rowState(for uid: String) -> PendingFriendActions.RowState {
        states[uid] ?? .add
    }

    func sendRequest(to uid: String) async throws {
        try record(.sendRequest(uid))
    }

    func respond(to uid: String, accept: Bool) async throws {
        try record(.respond(uid, accept: accept))
    }

    func cancelRequest(to uid: String) async throws {
        try record(.cancelRequest(uid))
    }

    func unblock(_ uid: String) async throws {
        try record(.unblock(uid))
    }

    private func record(_ call: Call) throws {
        calls.append(call)
        if let error { throw error }
    }
}

/// The store's pause before a search, held until the test lets it go, so a test decides
/// what happens "within 300 ms" without waiting for a clock.
@MainActor
final class PauseGate {
    /// Every pause asked for, in order.
    private(set) var asked: [Duration] = []
    /// False lets every pause through at once.
    var holds = true
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Pauses still waiting.
    var waitingCount: Int { waiting.count }

    func pause(_ duration: Duration) async throws {
        asked.append(duration)
        guard holds else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiting.append(continuation)
        }
    }

    func release() {
        let held = waiting
        waiting = []
        held.forEach { $0.resume() }
    }
}

/// Lets the main actor's waiting work run until `condition` holds, then a little longer so
/// whatever that work resumed has run too. Returns whether it came to hold.
@MainActor
@discardableResult
func settle(until condition: () -> Bool = { true }) async -> Bool {
    var held = condition()
    var turns = 0
    while !held && turns < 2_000 {
        await Task.yield()
        turns += 1
        held = condition()
    }
    for _ in 0..<20 {
        await Task.yield()
    }
    return held
}
