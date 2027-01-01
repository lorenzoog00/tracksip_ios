import Foundation

// The activity bell's pure logic: the rows of `activity/{uid}/items` (written only by
// `functions/activity.js`) with pending friend requests mixed in, what counts as unseen,
// and the words each row says. `ActivityStore` and the views use it; tests run it.

/// What a row is about. Reactions to my photo, a comment on it, a reply on a photo I
/// commented on, a mention, someone who accepted my friend request, someone whose request I
/// accepted, a friend who started a night, or someone who has me in their contacts.
nonisolated enum ActivityKind: String, Sendable {
    case reaction, comment, reply, mention, accepted, friends, night, contact

    var isAboutAPhoto: Bool { [.reaction, .comment, .reply, .mention].contains(self) }
}

/// One of the newest people on a reaction row (the server keeps three).
nonisolated struct ActivityReactor: Equatable, Sendable {
    var uid: String
    var username: String
    /// nil for a key this version doesn't know.
    var reaction: Reaction?
}

/// The photo a row is about: enough to draw its thumbnail and to open it.
nonisolated struct ActivityPhoto: Equatable, Sendable {
    var owner: String
    /// The owner's username when the row was written; empty when they had none.
    var ownerName: String
    /// The shared night's start in ms, exactly as its `started_at`.
    var startedAt: Int64
    var photoId: String
    /// The feed's light copy (or the photo as posted), https only.
    var thumbURL: URL?
    /// The 32 px preview, drawn blurred while `thumbURL` loads.
    var preview: Data?

    /// The photo's thread.
    var key: NightKey { NightKey(owner: owner, startedAt: startedAt, photoId: photoId) }
    /// Its night's id, the same as that night's `FeedItem.id`: once that night is no longer
    /// shown, the photo is gone.
    var nightId: String { NightKey(owner: owner, startedAt: startedAt).id }
}

/// One row of `activity/{uid}/items`.
nonisolated struct ActivityItem: Identifiable, Equatable, Sendable {
    /// `r_{thread}`, `c_{commentId}`, `a_{uid}`, `f_{uid}`, `n_{night}` or `k_{uid}`.
    var id: String
    var kind: ActivityKind
    /// When the row's newest event happened.
    var at: Date
    /// Opened from its push or with a tap: no longer unseen.
    var opened: Bool
    /// Who did it, and their username. nil on reaction rows.
    var from: String? = nil
    var fromName: String? = nil
    /// nil on the rows about a person or their night.
    var photo: ActivityPhoto? = nil
    /// The night a friend started; only on `night` rows.
    var night: NightKey? = nil
    var commentId: String? = nil
    var text: String? = nil
    /// Reaction rows: the newest reactors, how many people reacted in all, and which
    /// emojis, beer before water.
    var reactors: [ActivityReactor] = []
    var count: Int = 0
    var reactions: [Reaction] = []

    /// A row as the server writes it. nil for a kind this version doesn't know, a row
    /// without a time, a photo row without its owner, night start or a photo id of letters
    /// and digits, any row but a reaction without who did it, and a friend's night
    /// without its start. A comment whose night expired comes without its text.
    static func parse(_ data: [String: Any], id: String) -> ActivityItem? {
        guard let rawKind = data["kind"] as? String,
              let kind = ActivityKind(rawValue: rawKind),
              let at = ThreadValue.date(data["at"]),
              at.timeIntervalSince1970.isFinite
        else { return nil }

        let startedAt = millis(data["started_at"])
        var photo: ActivityPhoto?
        if kind.isAboutAPhoto {
            guard let owner = pathSegment(data["owner"]), let startedAt,
                  let photoId = data["photo_id"] as? String,
                  PushRoute.isValidPhotoId(photoId)
            else { return nil }
            photo = ActivityPhoto(
                owner: owner,
                ownerName: data["owner_name"] as? String ?? "",
                startedAt: startedAt,
                photoId: photoId,
                thumbURL: ThreadValue.httpsURL(data["thumb_url"]),
                preview: PhotoPost.previewData(data["preview"])
            )
        }

        let from = pathSegment(data["from"])
        let fromName = (data["from_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if kind != .reaction && (from == nil || fromName == nil) { return nil }
        let text = data["text"] as? String
        let night = kind == .night ? startedAt.map { NightKey(owner: from ?? "", startedAt: $0) } : nil
        if kind == .night && night == nil { return nil }

        let reactors = (data["reactors"] as? [Any] ?? []).compactMap { raw -> ActivityReactor? in
            guard let dict = raw as? [String: Any],
                  let uid = dict["uid"] as? String,
                  !uid.isEmpty
            else { return nil }
            return ActivityReactor(
                uid: uid,
                username: dict["username"] as? String ?? "",
                reaction: (dict["emoji"] as? String).flatMap { Reaction(rawValue: $0) }
            )
        }
        let emojis = data["emojis"] as? [String: Any] ?? [:]
        return ActivityItem(
            id: id,
            kind: kind,
            at: at,
            opened: data["opened"] as? Bool ?? false,
            from: from,
            fromName: fromName,
            photo: photo,
            night: night,
            commentId: data["comment_id"] as? String,
            text: text,
            reactors: reactors,
            count: max(reactors.count, tally(data["count"]) ?? 0),
            reactions: Reaction.allCases.filter { (tally(emojis[$0.rawValue]) ?? 0) > 0 }
        )
    }

    /// A uid as it sits in a document path: not empty, no "/".
    private static func pathSegment(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, !text.contains("/") else { return nil }
        return text
    }

    /// Whole ms after 1970, as `started_at` is written.
    private static func millis(_ value: Any?) -> Int64? {
        guard let number = ThreadValue.number(value),
              let ms = Int64(exactly: number),
              ms > 0
        else { return nil }
        return ms
    }

    /// A count from 0 up, capped so the Int conversion never traps.
    private static func tally(_ value: Any?) -> Int? {
        guard let number = ThreadValue.number(value), number.isFinite, number >= 0 else { return nil }
        return Int(min(number, 1_000_000))
    }
}

/// A friend request someone sent me, and when.
nonisolated struct PendingRequest: Equatable, Sendable {
    var profile: FriendProfile
    var createdAt: Date
}

/// One row of the list: an inbox row, a friend request, or a night of mine to go back to.
nonisolated enum ActivityRow: Identifiable, Equatable, Sendable {
    case item(ActivityItem)
    /// Pending, or accepted on the open list: "You and ana are now friends." in its place
    /// until the list closes, and then on the server's own `friends` row.
    case request(PendingRequest, accepted: Bool)
    case moment(NightMoment)

    var id: String {
        switch self {
        case .item(let item): return item.id
        case .request(let request, _): return "q_\(request.profile.uid)"
        case .moment(let moment): return moment.id
        }
    }

    var isMoment: Bool { if case .moment = self { true } else { false } }

    /// The row's newest event, or when the request or the notification was sent.
    var at: Date {
        switch self {
        case .item(let item): return item.at
        case .request(let request, _): return request.createdAt
        case .moment(let moment): return moment.at
        }
    }
}

nonisolated enum ActivityFeed {
    /// The newest inbox rows read.
    static let listLimit = 100

    /// The incoming requests, each with when it was sent, in the profiles' order. One
    /// whose `created_at` wasn't read is kept, dated `.distantPast`: it never counts as
    /// unseen, as the server's count leaves it out too.
    static func pendingRequests(profiles: [FriendProfile], dates: [String: Date]) -> [PendingRequest] {
        profiles.map { PendingRequest(profile: $0, createdAt: dates[$0.uid] ?? .distantPast) }
    }

    /// What the list shows, newest first (a tie goes by id). Leaves out rows from or on the
    /// photo of someone blocked, and takes blocked people out of reaction rows. Once a night is no
    /// longer shown, its photos, comments and reactions are gone, and its rows only say who did
    /// something (`visibleNights` is nil until the nights are known). A request in `kept` that is no longer pending was accepted
    /// on the open list, and says so itself: the server's row about it waits for the list to close.
    static func rows(items: [ActivityItem], requests: [PendingRequest], kept: [PendingRequest],
                     moments: [NightMoment] = [], visibleNights: Set<String>?,
                     blocked: Set<String>) -> [ActivityRow] {
        var rows: [ActivityRow] = []
        var ids = Set<String>()
        // Each id once: a list with the same id twice misdraws its rows.
        func add(_ row: ActivityRow) {
            if ids.insert(row.id).inserted { rows.append(row) }
        }
        moments.forEach { add(.moment($0)) }
        let answered = Set(kept.map(\.profile.uid))
        for item in items where item.kind != .friends || !answered.contains(item.from ?? "") {
            if let item = shown(item, visibleNights: visibleNights, blocked: blocked) {
                add(.item(item))
            }
        }
        let pending = Set(requests.map(\.profile.uid))
        for request in requests where !blocked.contains(request.profile.uid) {
            add(.request(request, accepted: false))
        }
        for request in kept where !pending.contains(request.profile.uid) && !blocked.contains(request.profile.uid) {
            add(.request(request, accepted: true))
        }
        return rows.sorted { $0.at != $1.at ? $0.at > $1.at : $0.id < $1.id }
    }

    /// The item as the list shows it, or nil when it must not show. The server rebuilds a
    /// reaction row after a block, but until then the blocked person leaves its names and
    /// its count here; with nobody left to name, the row goes.
    private static func shown(_ item: ActivityItem, visibleNights: Set<String>?,
                              blocked: Set<String>) -> ActivityItem? {
        if let from = item.from, blocked.contains(from) { return nil }
        var shown = item
        if let photo = item.photo {
            if blocked.contains(photo.owner) { return nil }
            if let visibleNights, !visibleNights.contains(photo.nightId) {
                shown.photo?.thumbURL = nil
                shown.photo?.preview = nil
                shown.text = nil
                shown.reactions = []
            }
        }
        guard item.kind == .reaction else { return shown }
        let left = item.reactors.filter { !blocked.contains($0.uid) }
        guard left.contains(where: { !$0.username.isEmpty }) else { return nil }
        if left.count < item.reactors.count {
            shown.reactors = left
            shown.count = max(left.count, item.count - (item.reactors.count - left.count))
            // When the row names everyone left, its emojis are theirs alone.
            if shown.count == left.count {
                shown.reactions = Reaction.allCases.filter { reaction in left.contains { $0.reaction == reaction } }
            }
        }
        return shown
    }

    /// An unopened row newer than `seen_at`, or a pending request sent after it. Without
    /// `seenAt` (the bell was never opened), every unopened row and every pending request.
    static func isUnseen(_ row: ActivityRow, seenAt: Date?) -> Bool {
        let seen = seenAt ?? .distantPast
        switch row {
        case .item(let item): return !item.opened && item.at > seen
        case .request(let request, let accepted): return !accepted && request.createdAt > seen
        case .moment(let moment): return !moment.opened && moment.at > seen
        }
    }

    /// 0 until the inbox doc has been read and its rows have answered (`loaded`), and 0 while
    /// the list is open (`viewing`).
    static func unseenCount(_ rows: [ActivityRow], seenAt: Date?, loaded: Bool, viewing: Bool) -> Int {
        guard loaded, !viewing else { return 0 }
        return rows.filter { isUnseen($0, seenAt: seenAt) }.count
    }

    /// The ids of the "New" section: whatever is unseen as of `since` (the `seen_at` from
    /// before the list opened), plus `previous`, so a row opened from the list stays new.
    static func newIds(_ rows: [ActivityRow], since: Date?, previous: Set<String>) -> Set<String> {
        previous.union(rows.filter { isUnseen($0, seenAt: since) }.map(\.id))
    }

    /// "New" and "Earlier", each in the order of `rows`.
    static func split(_ rows: [ActivityRow], newIds: Set<String>) -> (new: [ActivityRow], earlier: [ActivityRow]) {
        (new: rows.filter { newIds.contains($0.id) }, earlier: rows.filter { !newIds.contains($0.id) })
    }

    /// The row of `username`'s friend request, pending or accepted on the open list, whatever
    /// the case of either name: where a request push lands. nil while there is none.
    static func requestRowId(in rows: [ActivityRow], username: String) -> String? {
        let wanted = username.lowercased()
        guard !wanted.isEmpty else { return nil }
        return rows.first { row in
            guard case .request(let request, _) = row else { return false }
            return request.profile.username.lowercased() == wanted
        }?.id
    }

    /// The red badge's number.
    static func badgeText(_ count: Int) -> String {
        count > 99 ? "99+" : "\(count)"
    }
}

/// The words of the activity list.
nonisolated enum ActivityText {
    /// A run of a row's text: a name is set in bold.
    nonisolated enum Part: Equatable {
        case name(String), text(String)
    }

    /// What a row says, names apart; never two text runs in a row.
    static func parts(_ row: ActivityRow) -> [Part] {
        switch row {
        case .item(let item):
            return merged(itemParts(item))
        case .request(let request, accepted: false):
            return [.name(request.profile.username), .text(String(localized: " sent you a friend request."))]
        case .request(let request, accepted: true):
            return friends(request.profile.username)
        case .moment(let moment):
            return [.name(moment.title), .text(". " + moment.summary)]
        }
    }

    /// What a row says, as one string (VoiceOver, tests).
    static func plain(_ row: ActivityRow) -> String {
        var line = ""
        for part in parts(row) {
            switch part {
            case .name(let run), .text(let run): line += run
            }
        }
        return line
    }

    /// A comment on one line in straight quotes: line breaks become spaces, runs of spaces
    /// one, the ends trimmed. Never cut here: the row's line limit does that.
    static func quote(_ text: String) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return "\"\(flat)\""
    }

    /// How long ago, short: "now" under a minute (or with a clock a little ahead), then
    /// "2m", "1h", "3d" and "2w". Capped so the Int conversion never traps on bad data.
    static func ago(_ interval: TimeInterval) -> String {
        guard interval >= 60 else { return String(localized: "now") }
        let minutes = Int(min(interval, 1e12) / 60)
        if minutes < 60 { return String(localized: "\(minutes)m") }
        let hours = minutes / 60
        if hours < 24 { return String(localized: "\(hours)h") }
        let days = hours / 24
        if days < 7 { return String(localized: "\(days)d") }
        return String(localized: "\(days / 7)w")
    }

    /// `ago` for VoiceOver, which reads "4m" letter by letter: "just now", "4 minutes ago",
    /// "1 hour ago", "3 days ago", "2 weeks ago".
    static func spokenAgo(_ interval: TimeInterval) -> String {
        guard interval >= 60 else { return String(localized: "just now") }
        let minutes = Int(min(interval, 1e12) / 60)
        if minutes < 60 { return counted(minutes, String(localized: "minute")) }
        let hours = minutes / 60
        if hours < 24 { return counted(hours, String(localized: "hour")) }
        let days = hours / 24
        if days < 7 { return counted(days, String(localized: "day")) }
        return counted(days / 7, String(localized: "week"))
    }

    /// "1 minute ago", "3 minutes ago".
    private static func counted(_ count: Int, _ unit: String) -> String {
        count == 1 ? String(localized: "1 \(unit) ago") : String(localized: "\(count) \(unit)s ago")
    }

    /// The bell's VoiceOver label.
    static func bellLabel(_ count: Int) -> String {
        count > 0 ? String(localized: "Activity, \(count) new") : String(localized: "Activity")
    }

    /// The title of a photo opened from its row.
    static func photoTitle(ownerName: String, isMine: Bool) -> String {
        if isMine { return String(localized: "Your photo") }
        return ownerName.isEmpty ? String(localized: "Photo") : String(localized: "@\(ownerName)'s photo")
    }

    private static func itemParts(_ item: ActivityItem) -> [Part] {
        let from = Part.name(item.fromName ?? "")
        let said = quote(item.text ?? "")
        let isGone = item.text == nil
        let then = isGone ? "." : ": \(said)"
        let onOwnPhoto = item.from != nil && item.from == item.photo?.owner
        switch item.kind {
        case .reaction:
            let names = item.reactors.map(\.username).filter { !$0.isEmpty }
            let emoji = item.reactions.isEmpty ? "" : " " + item.reactions.map(\.emoji).joined()
            // Two keys for the same English: Spanish says it differently of one and of many.
            let reacted = item.count > 1
                ? String(localized: "activity.reactedMany", defaultValue: " reacted\(emoji) to your photo.")
                : String(localized: "activity.reactedOne", defaultValue: " reacted\(emoji) to your photo.")
            return people(names, total: item.count) + [.text(reacted)]
        case .comment:
            return [from, .text(isGone ? String(localized: " commented on your photo.") : String(localized: " commented: \(said)"))]
        case .reply:
            if onOwnPhoto { return [from, .text(String(localized: " replied on their photo") + then)] }
            return [from, .text(String(localized: " also commented on "))] + whosePhoto(item.photo, then: then)
        case .mention:
            if onOwnPhoto { return [from, .text(String(localized: " mentioned you on their photo") + then)] }
            return [from, .text(String(localized: " mentioned you on "))] + whosePhoto(item.photo, then: then)
        case .accepted:
            return [from, .text(String(localized: " accepted your friend request."))]
        case .friends:
            return friends(item.fromName ?? "")
        case .night:
            return [from, .text(String(localized: " started a night."))]
        case .contact:
            return [from, .text(String(localized: " is on Tracksip. Add them as a friend."))]
        }
    }

    /// "You and ana are now friends."
    private static func friends(_ name: String) -> [Part] {
        [.text(String(localized: "You and ")), .name(name), .text(String(localized: " are now friends."))]
    }

    /// "beto", "beto and lu", "beto, lu and ana", or "beto, lu and 3 others": everyone up
    /// to three when all have a name, else the first two and how many more.
    private static func people(_ names: [String], total: Int) -> [Part] {
        let all = max(total, names.count)
        let shown = all <= 3 && names.count == all ? names : Array(names.prefix(2))
        let others = all - shown.count
        var parts: [Part] = []
        for (index, name) in shown.enumerated() {
            if index > 0 {
                parts.append(.text(index == shown.count - 1 && others == 0 ? String(localized: " and ") : ", "))
            }
            parts.append(.name(name))
        }
        if others > 0 {
            let more = others == 1 ? String(localized: "1 other") : String(localized: "\(others) others")
            parts.append(.text(shown.isEmpty ? more : String(localized: " and \(more)")))
        }
        return parts
    }

    /// "beto's photo", or "a photo" when the owner's name is missing.
    private static func whosePhoto(_ photo: ActivityPhoto?, then rest: String) -> [Part] {
        let owner = photo?.ownerName ?? ""
        if owner.isEmpty { return [.text(String(localized: "a photo\(rest)"))] }
        return [.name(owner), .text(String(localized: "'s photo\(rest)"))]
    }

    /// Text runs next to each other as one.
    private static func merged(_ parts: [Part]) -> [Part] {
        var result: [Part] = []
        for part in parts {
            if case .text(let next) = part, case .text(let last)? = result.last {
                result[result.count - 1] = .text(last + next)
            } else {
                result.append(part)
            }
        }
        return result
    }
}

/// A photo opened from its row or its push: its thread, the owner's name as the row
/// carried it (empty from a push), the comment to mark (none from a reaction row) and the
/// row it came from.
nonisolated struct ActivityPhotoTarget: Hashable, Identifiable {
    var key: NightKey
    var ownerName: String
    var commentId: String?
    var itemId: String?

    /// The thread, and the comment when there is one: the same photo's sheet marked and
    /// not marked are two different items.
    var id: String { key.id + (commentId ?? "") }
}

/// Where a tapped activity push leads once Social takes it (`Router.pendingActivity`).
/// Its row, when it has one, counts as opened.
nonisolated enum ActivityOpen: Equatable, Sendable {
    /// A reaction, comment, reply or mention: the photo, with the comment marked.
    case photo(ActivityPhotoTarget)
    /// A friend request: the bell's list, with the sender's request brought into view.
    case requests(username: String?)
    /// My friend request was accepted, or a friend started `night`: that night while it is
    /// shown, else the friend's profile, else the bell's list.
    case friend(username: String, itemId: String?, night: NightKey? = nil)
}

/// What `ActivityPhotoScreen` shows: which post, which comment is marked, and its title.
nonisolated enum ActivityPhotoResolve {
    /// The feed's own item if loaded; else the post read from its doc on its night; nil when gone.
    static func item(target: ActivityPhotoTarget, feedItems: [PhotoFeedItem], nights: [FeedItem],
                     post: PhotoPost?, myUid: String) -> PhotoFeedItem? {
        if let loaded = feedItems.first(where: { $0.threadKey == target.key }) { return loaded }
        // A photo shows only on its night as FriendsStore lists it (mine or a friend's),
        // like on the feed; a post read for another photo is never this one.
        let nightKey = NightKey(owner: target.key.owner, startedAt: target.key.startedAt)
        guard let post,
              NightKey(owner: post.owner, startedAt: post.startedAt, photoId: post.id) == target.key,
              let listed = nights.first(where: { $0.key == nightKey })
        else { return nil }
        return PhotoFeedItem(profile: listed.profile, night: listed.night, post: post,
                             isMine: !myUid.isEmpty && listed.profile.uid == myUid)
    }

    /// The comment to mark: `wanted`, only while it is among the comments shown. A deleted
    /// one, or one by someone blocked, marks nothing, and the sheet opens as usual.
    static func highlight(commentIds: [String], wanted: String?) -> String? {
        guard let wanted, !wanted.isEmpty, commentIds.contains(wanted) else { return nil }
        return wanted
    }

    /// The owner's name: as the row carried it, or, from a push (which names nobody), as
    /// their night has it. Empty while that night isn't listed.
    static func ownerName(target: ActivityPhotoTarget, nights: [FeedItem]) -> String {
        guard target.ownerName.isEmpty else { return target.ownerName }
        let nightKey = NightKey(owner: target.key.owner, startedAt: target.key.startedAt)
        return nights.first { $0.key == nightKey }?.profile.username ?? ""
    }

    /// The screen's title: "Your photo", "@ana's photo", or "Photo" with no name to give.
    static func title(target: ActivityPhotoTarget, nights: [FeedItem], myUid: String) -> String {
        ActivityText.photoTitle(ownerName: ownerName(target: target, nights: nights),
                                isMine: !myUid.isEmpty && target.key.owner == myUid)
    }
}
