import Foundation

nonisolated struct FriendProfile: Equatable, Sendable {
    var uid: String
    var username: String
    var photoURL: URL?
    var avatarColor: String
    /// The display name, shown above the @username; nil when unset. Names aren't
    /// unique, so the @username always shows with one.
    var name: String? = nil

    /// A profile from a callable's profile card (searchUsers, suggestFriends,
    /// matchContacts), which carries its own "uid", or from a `public_profiles`
    /// doc, whose id is passed as `uid`. Nil without a uid or a username.
    nonisolated static func parse(_ data: [String: Any], uid: String? = nil) -> FriendProfile? {
        guard let id = uid ?? data["uid"] as? String,
              let username = data["username"] as? String else { return nil }
        return FriendProfile(
            uid: id,
            username: username,
            photoURL: (data["photo_url"] as? String).flatMap { URL(string: $0) },
            avatarColor: data["avatar_color"] as? String ?? "",
            name: displayName(data["name"])
        )
    }

    /// A display name as stored or returned by the server, trimmed; nil when
    /// missing, null, not a string or blank.
    nonisolated static func displayName(_ raw: Any?) -> String? {
        guard let trimmed = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// Someone "You might know", with why: shared friends or your contacts.
struct PersonSuggestion: Equatable, Identifiable {
    enum Reason: Equatable {
        /// `via` is one of the shared friends, nil if their profile is gone.
        case mutualFriends(count: Int, via: String?)
        case contact

        /// Why, in words: the grey line under a suggested row, and the line under a
        /// suggested person's profile header.
        var subtitle: String {
            switch self {
            case .contact:
                return String(localized: "In your contacts")
            case .mutualFriends(let count, let via):
                guard let via else { return count == 1 ? String(localized: "1 friend in common") : String(localized: "\(count) friends in common") }
                switch count {
                case ..<2: return String(localized: "Friends with @\(via)")
                case 2: return String(localized: "Friends with @\(via) and 1 other")
                default: return String(localized: "Friends with @\(via) and \(count - 1) others")
                }
            }
        }
    }

    var profile: FriendProfile
    var reason: Reason
    var id: String { profile.uid }

    /// What Find friends may show: never me, nor anyone I've blocked (a cached list
    /// can predate a block).
    static func visible(_ list: [PersonSuggestion], myUid: String?, blocked: Set<String>) -> [PersonSuggestion] {
        list.filter { $0.profile.uid != myUid && !blocked.contains($0.profile.uid) }
    }

    /// The grey line under the username.
    var subtitle: String { reason.subtitle }
}

/// One night on the feed. A person can have two at once (a live night and the ended
/// one before it), so identity is the night, not the person. Nonisolated so
/// `PhotoFeedOrdering` can read it.
nonisolated struct FeedItem: Identifiable {
    var profile: FriendProfile
    var night: SharedNight

    /// The night's thread: owner and start.
    var key: NightKey { NightKey(owner: profile.uid, night: night) }
    /// `{uid}_{startedAtMs}`, unique per night.
    var id: String { key.id }
}

/// The feed card's drink chips: "Beer ×3", "Tequila ×1".
nonisolated enum DrinkSummary {
    /// Grouped by name; most drunk first, ties by which came first.
    static func chips(_ drinks: [SharedDrink]) -> [(name: String, icon: String, count: Int)] {
        var groups: [(name: String, icon: String, count: Int, first: Date, order: Int)] = []
        var index: [String: Int] = [:]
        for drink in drinks {
            if let i = index[drink.name] {
                groups[i].count += 1
                if drink.at < groups[i].first { groups[i].first = drink.at }
            } else {
                let n = groups.count
                index[drink.name] = n
                groups.append((name: drink.name, icon: drink.icon, count: 1, first: drink.at, order: n))
            }
        }
        return groups
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                if a.first != b.first { return a.first < b.first }
                return a.order < b.order
            }
            .map { (name: $0.name, icon: $0.icon, count: $0.count) }
    }
}

enum FeedOrdering {
    /// One person's nights: the main `shared_nights` doc (live, or the latest ended)
    /// and the ended copies under it, one item per night. A night in both comes from
    /// the main doc. Expiry is left to `sections`.
    static func merge(profile: FriendProfile, main: SharedNight?, ended: [SharedNight]) -> [FeedItem] {
        var seen = Set<Int64>()
        var items: [FeedItem] = []
        let all: [SharedNight] = (main.map({ [$0] }) ?? []) + ended
        for night in all {
            if seen.insert(night.startedAtMs).inserted {
                items.append(FeedItem(profile: profile, night: night))
            }
        }
        return items
    }

    /// Per night, not per person. Drops expired nights. Live (open) nights first by most
    /// recent drink; finished nights by most recent end.
    static func sections(_ items: [FeedItem], now: Date) -> (live: [FeedItem], recent: [FeedItem]) {
        let unexpired = items.filter { $0.night.expiresAt > now }
        let live = unexpired
            .filter { $0.night.isLive(now: now) }
            .sorted { $0.night.lastDrinkAt > $1.night.lastDrinkAt }
        let recent = unexpired
            .filter { $0.night.endedAt != nil }
            .sorted { ($0.night.endedAt ?? .distantPast) > ($1.night.endedAt ?? .distantPast) }
        return (live, recent)
    }
}
