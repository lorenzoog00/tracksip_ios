import CoreGraphics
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

/// A night's photos are one card on the feed: its newest photo leads, and a swipe goes to the
/// earlier ones, with page dots under them (Instagram's carousel).
nonisolated enum NightPhotoPages {
    private static func sameNight(_ a: PhotoFeedItem, _ b: PhotoFeedItem) -> Bool {
        a.post.owner == b.post.owner && a.post.startedAt == b.post.startedAt
    }

    /// The feed's cards: each night's newest photo, in the order the posts came.
    static func leads(_ posts: [PhotoFeedItem]) -> [PhotoFeedItem] {
        posts.filter { item in
            !posts.contains { sameNight($0, item) && $0.post.takenAt > item.post.takenAt }
        }
    }

    /// A card's pages, newest first: the photo leading it, then its night's earlier ones.
    static func pages(of lead: PhotoFeedItem, in posts: [PhotoFeedItem]) -> [PhotoFeedItem] {
        let earlier = posts
            .filter { sameNight($0, lead) && $0.post.takenAt < lead.post.takenAt }
            .sorted { $0.post.takenAt > $1.post.takenAt }
        return [lead] + earlier
    }

    /// For each post, the card it shows on: its night's lead.
    static func leadIds(_ posts: [PhotoFeedItem]) -> [String: String] {
        let leads = leads(posts)
        var ids: [String: String] = [:]
        for item in posts {
            ids[item.id] = leads.first { sameNight($0, item) }?.id ?? item.id
        }
        return ids
    }
}

/// Where a sideways drag on a card's photo takes it: a quarter of the photo's width, or a
/// flick that would carry it that far, turns the page; at either end the photo only gives.
nonisolated enum PhotoPaging {
    /// The share of the width a drag must reach.
    static let turnShare: CGFloat = 0.25

    /// Sideways more than up or down: a page turn, not the feed's scroll.
    static func isSideways(_ translation: CGSize) -> Bool {
        abs(translation.width) > abs(translation.height)
    }

    /// +1 to the next (earlier) photo, -1 back, 0 to stay.
    static func step(translation: CGFloat, predicted: CGFloat, width: CGFloat) -> Int {
        let reach = abs(predicted) > abs(translation) ? predicted : translation
        guard width > 0, abs(reach) >= width * turnShare else { return 0 }
        return reach < 0 ? 1 : -1
    }

    /// How far the photo follows the finger: a third of the way past the first or last page.
    static func offset(_ translation: CGFloat, index: Int, count: Int) -> CGFloat {
        let pastEnd = (index == 0 && translation > 0) || (index >= count - 1 && translation < 0)
        return pastEnd ? translation / 3 : translation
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
