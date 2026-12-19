import Foundation

// The decisions behind direction A's "now" (the owner's pick, 2026-12-17), apart from the views
// so they are tested. All of it runs on the phone, from posts and nights it already has.

/// My photo and a friend's taken a few minutes apart: a ¡Salud!. It rewards posting at the
/// same time, never drinking.
nonisolated struct CheersPair: Identifiable, Equatable {
    let mine: PhotoFeedItem
    let friend: PhotoFeedItem

    var id: String { "\(mine.id)|\(friend.id)" }
    /// The later of the two photos: where the pair shows in the feed, and the time it names.
    var at: Date { max(mine.post.takenAt, friend.post.takenAt) }
    /// The newer of the two posts, which the pair's row goes above.
    var newerPostId: String { mine.post.takenAt >= friend.post.takenAt ? mine.id : friend.id }
    var apart: TimeInterval { abs(mine.post.takenAt.timeIntervalSince(friend.post.takenAt)) }
}

nonisolated enum Cheers {
    /// "A few minutes apart".
    static let window: TimeInterval = 5 * 60

    /// Each friend's photo pairs with my nearest photo within `window`; each of my photos
    /// pairs at most once with each friend, and each friend's photo at most once. Newest first.
    static func pairs(in posts: [PhotoFeedItem], window: TimeInterval = Cheers.window) -> [CheersPair] {
        let mine = posts.filter(\.isMine)
        let theirs = posts.filter { !$0.isMine }
        var candidates: [CheersPair] = []
        for friend in theirs {
            for own in mine {
                let pair = CheersPair(mine: own, friend: friend)
                if pair.apart <= window { candidates.append(pair) }
            }
        }
        var usedFriendPosts: Set<String> = []
        var usedMineWithFriend: Set<String> = []
        var result: [CheersPair] = []
        for pair in candidates.sorted(by: { $0.apart < $1.apart }) {
            let mineWithFriend = "\(pair.mine.id)|\(pair.friend.profile.uid)"
            guard !usedFriendPosts.contains(pair.friend.id), !usedMineWithFriend.contains(mineWithFriend) else { continue }
            usedFriendPosts.insert(pair.friend.id)
            usedMineWithFriend.insert(mineWithFriend)
            result.append(pair)
        }
        return result.sorted { $0.at > $1.at }
    }

    /// How recent a pair must be to come up full screen: an older one only shows in the feed.
    static let fresh: TimeInterval = 30 * 60

    /// The pair to show full screen: the newest one, if it is fresh and not shown yet.
    static func next(_ pairs: [CheersPair], shown: Set<String>, now: Date) -> CheersPair? {
        pairs.first { !shown.contains($0.id) && now.timeIntervalSince($0.at) <= fresh }
    }

    /// The pairs already shown, kept on the phone as one line each; the newest `keep` only,
    /// since a pair is gone from the feed in a day.
    static func decodeShown(_ raw: String) -> [String] {
        raw.split(separator: "\n").map(String.init)
    }

    static func encodeShown(_ ids: [String], adding id: String, keep: Int = 40) -> String {
        (ids.filter { $0 != id } + [id]).suffix(keep).joined(separator: "\n")
    }

    static func title(friend: String) -> String { "¡Salud, \(friend)!" }

    /// "You posted within a minute of each other." / "You posted 3 minutes apart."
    static func apartLine(_ interval: TimeInterval) -> String {
        let minutes = FriendNightFormat.wholeMinutes(interval)
        let lead = minutes < 1 ? "You posted within a minute of each other."
            : (minutes == 1 ? "You posted a minute apart." : "You posted \(minutes) minutes apart.")
        return lead + " Your two photos show together in the feed."
    }

    /// "You and leo · cheers at 23:50".
    static func pairLine(friend: String, at time: String) -> String {
        "You and \(friend) · cheers at \(time)"
    }

    static func cheersButton(friend: String) -> String { "Cheers on \(friend)'s photo" }

    /// The friend for "leo is out too": while I'm out and can post, the friend out longest who
    /// has no ¡Salud! with me yet tonight. None while I'm not out.
    static func outTooFriend(_ row: [FeedItem], iCanPost: Bool, paired: Set<String>, now: Date) -> FriendProfile? {
        guard iCanPost else { return nil }
        return row
            .filter { $0.night.isLive(now: now) && !paired.contains($0.profile.uid) }
            .min { $0.night.startedAt < $1.night.startedAt }?
            .profile
    }

    /// The card that invites a ¡Salud!: "leo is out too".
    static func outToo(_ friend: String) -> String { "\(friend) is out too" }
    static let outTooLine = "Post a photo at the same time and you cheers"
}

/// One card of the feed: a photo, or the photos of a night that has ended.
nonisolated struct FeedCard: Identifiable, Equatable {
    /// Oldest first: the card opens on the night's first photo. One for a plain card.
    let pages: [PhotoFeedItem]
    /// The newest of them. Its id is the card's, so the card it was while the night was live
    /// keeps its place in the list when the night's photos fold into it.
    let lead: PhotoFeedItem
    /// Where it sits in the feed: the photo's time, or the night's end.
    let at: Date

    var id: String { lead.id }
}

/// The owner on 1.0.34: live photos one by one in time order, and once a friend's night is
/// over, the whole night on one card to swipe through.
nonisolated enum FeedCards {
    static func sameNight(_ a: PhotoFeedItem, _ b: PhotoFeedItem) -> Bool {
        a.post.owner == b.post.owner && a.post.startedAt == b.post.startedAt
    }

    /// The feed's cards, newest first. While a night is live each photo is its own card. Once
    /// it has ended its photos fold into one card at the night's end; an ended night of one
    /// photo stays a plain card at the photo's time.
    static func cards(_ posts: [PhotoFeedItem], now: Date) -> [FeedCard] {
        var cards: [FeedCard] = []
        var folded: Set<String> = []
        for item in posts where !folded.contains(item.id) {
            let night = item.night.isLive(now: now) ? [item]
                : posts.filter { sameNight($0, item) }.sorted { $0.post.takenAt < $1.post.takenAt }
            guard night.count > 1, let first = night.first, let lead = night.last else {
                cards.append(FeedCard(pages: [item], lead: item, at: item.post.takenAt))
                continue
            }
            folded.formUnion(night.map(\.id))
            let end = max(first.night.endedAt ?? first.night.lastDrinkAt, lead.post.takenAt)
            cards.append(FeedCard(pages: night, lead: lead, at: end))
        }
        // Newest first; cards at the same time keep the posts' order.
        return cards.enumerated()
            .sorted { $0.element.at != $1.element.at ? $0.element.at > $1.element.at : $0.offset < $1.offset }
            .map(\.element)
    }

    /// The photos in the order the feed shows them: each card's first page, then its second, a
    /// swipe away. Photos load ahead along this, so a folded card's first photo is ready when
    /// it scrolls in, not its newest.
    static func loadOrder(_ cards: [FeedCard]) -> [PhotoFeedItem] {
        cards.flatMap { $0.pages.prefix(2) }
    }

    /// For each photo, the card it shows on: a ¡Salud! shows above the card its newer photo is on.
    static func cardIds(_ cards: [FeedCard]) -> [String: String] {
        var ids: [String: String] = [:]
        for card in cards {
            for page in card.pages { ids[page.id] = card.id }
        }
        return ids
    }
}

/// The "out tonight" strip's words: no BAC, only who is out and for how long.
nonisolated enum OutTonightCopy {
    /// "Out tonight · 4" while someone is out; "Out earlier" when every night shown has ended.
    static func heading(liveCount: Int) -> String {
        liveCount > 0 ? "Out tonight · \(liveCount)" : LiveNowHeading.title(anyLive: false)
    }

    /// How long they've been out: "40 min", "1 h", "2 h".
    static func timeOut(since start: Date, now: Date) -> String {
        let minutes = FriendNightFormat.wholeMinutes(now.timeIntervalSince(start))
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h"
    }

    /// "out for 40 minutes", "out for 2 hours".
    static func spokenTimeOut(since start: Date, now: Date) -> String {
        let minutes = FriendNightFormat.wholeMinutes(now.timeIntervalSince(start))
        if minutes < 60 { return minutes == 1 ? "out for 1 minute" : "out for \(minutes) minutes" }
        let hours = minutes / 60
        return hours == 1 ? "out for 1 hour" : "out for \(hours) hours"
    }
}
