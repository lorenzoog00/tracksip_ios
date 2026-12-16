import Foundation

/// The rules of the Friends screen: who each section lists, in which order, and how many
/// rows it shows before "See all". Pure, so every rule is tested without a screen.
enum FriendsLayout {
    /// Rows a section shows on the Friends screen; the rest are behind "See all".
    static let contactMatchRows = 3
    static let inviteRows = 2
    static let suggestionRows = 3
    static let friendRows = 5

    /// Live first, then by username.
    static func orderedFriends(_ friends: [FriendProfile], liveUids: Set<String>) -> [FriendProfile] {
        let byUsername = friends.sorted {
            $0.username.localizedCaseInsensitiveCompare($1.username) == .orderedAscending
        }
        return byUsername.filter { liveUids.contains($0.uid) }
            + byUsername.filter { !liveUids.contains($0.uid) }
    }

    /// Drops me, blocked people, friends, and anyone already listed as a contact match.
    /// Each person once, whatever the list says: two rows with one id misdraw.
    static func suggestions(_ all: [PersonSuggestion], snapshot: FriendsSnapshot,
                            contactMatches: [FriendProfile]) -> [PersonSuggestion] {
        var hidden = notToSuggest(snapshot)
        hidden.formUnion(contactMatches.map(\.uid))
        return all.filter { hidden.insert($0.profile.uid).inserted }
    }

    /// Contact matches minus me, friends and blocked people, each once.
    static func contactMatches(_ result: ContactMatchResult, snapshot: FriendsSnapshot) -> [FriendProfile] {
        var hidden = notToSuggest(snapshot)
        return result.profiles
            .map { $0.profile }
            .filter { hidden.insert($0.uid).inserted }
    }

    /// The requests the Requests section lists. A row follows its button before the server
    /// answers (`rowState` is `FriendsStore.rowState(for:)`): a request being declined goes
    /// at once, and so does one of mine being cancelled. One just accepted stays, with the
    /// way to the profile, until the person is listed as a friend.
    static func requests(_ snapshot: FriendsSnapshot,
                         rowState: (String) -> PendingFriendActions.RowState)
        -> (incoming: [PendingRequest], outgoing: [FriendProfile]) {
        let friendUids = Set(snapshot.friends.map(\.uid))
        let incoming = snapshot.incoming.filter { request in
            rowState(request.profile.uid) != .add && !friendUids.contains(request.profile.uid)
        }
        let outgoing = snapshot.outgoing.filter { rowState($0.uid) == .pending }
        return (incoming, outgoing)
    }

    /// The first `limit` rows of a section, and whether "See all" has more to show.
    static func page<Item>(_ items: [Item], limit: Int) -> (shown: [Item], hasMore: Bool) {
        (Array(items.prefix(limit)), items.count > limit)
    }

    /// "No friends yet": nobody added and no request either way. Not before the profile
    /// has answered, when nothing is known yet.
    static func showsNoFriends(_ snapshot: FriendsSnapshot) -> Bool {
        snapshot.profileLoaded && snapshot.friends.isEmpty
            && snapshot.incoming.isEmpty && snapshot.outgoing.isEmpty
    }

    /// A row's first line: the name, or the @username when the person has none.
    static func rowTitle(_ profile: FriendProfile) -> String {
        profile.name ?? "@\(profile.username)"
    }

    /// A row's second line: the @username under a name (names are not unique, so it
    /// always shows with one), then `detail`, such as why the person is suggested.
    static func rowDetail(_ profile: FriendProfile, detail: String?) -> String? {
        let username: String? = profile.name == nil ? nil : "@\(profile.username)"
        let parts = [username, detail].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The people whose name or username holds what was typed in the contacts list's own
    /// search; everyone for an empty search.
    static func filter(people: [FriendProfile], query: String) -> [FriendProfile] {
        var typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.hasPrefix("@") { typed.removeFirst() }
        guard !typed.isEmpty else { return people }
        return people.filter { person in
            person.username.localizedStandardContains(typed)
                || (person.name?.localizedStandardContains(typed) ?? false)
        }
    }

    /// The contacts whose name holds what was typed; all of them for an empty search.
    static func filter(contacts: [ContactEntry], query: String) -> [ContactEntry] {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return contacts }
        return contacts.filter { $0.name.localizedStandardContains(typed) }
    }

    /// What the search field holds as a query: trimmed, without one leading "@". Nil under
    /// two characters, which the server does not search.
    static func strippedQuery(_ raw: String) -> String? {
        var query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.hasPrefix("@") { query.removeFirst() }
        return query.count >= 2 ? query : nil
    }

    /// Me, everyone I blocked and my friends: never offered as someone to add.
    private static func notToSuggest(_ snapshot: FriendsSnapshot) -> Set<String> {
        var hidden = snapshot.blockedUids
        hidden.formUnion(snapshot.friends.map(\.uid))
        if let me = snapshot.myUid { hidden.insert(me) }
        return hidden
    }
}
