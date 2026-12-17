import Foundation

/// Where I stand with the person whose profile is open, which decides everything under its
/// header.
nonisolated enum FriendProfileRelation: Equatable {
    /// A friend: their stats and their nights.
    case friend
    /// Nobody has asked: "Add friend".
    case add
    /// They asked: "Accept".
    case accept
    /// I asked: "Requested", which offers to take it back.
    case pending
    /// Just accepted, and the friends list has not caught up: "Friends", with the stats on
    /// their way.
    case accepted

    /// - Parameters:
    ///   - isFriend: The friends list has them.
    ///   - rowState: Where I stand with them, changed on a tap before the server answers.
    static func of(isFriend: Bool, rowState: PendingFriendActions.RowState) -> FriendProfileRelation {
        guard !isFriend else { return .friend }
        switch rowState {
        case .add: return .add
        case .accept: return .accept
        case .pending: return .pending
        case .friend: return .accepted
        }
    }
}

/// What a profile has read so far: their card as last read, their stats, and how far the
/// reads got. Plain values, so the rules for what it shows are tested without the server.
nonisolated struct FriendProfileState: Equatable {
    /// What the stats part of a friend's profile shows.
    nonisolated enum StatsDisplay: Equatable {
        /// The first stats read is out.
        case loading
        /// A friend with nights counted.
        case filled(ProfileStats)
        /// No stats, or none that count a night.
        case empty
        /// The read failed (offline, say) and none were read before.
        case failed
    }

    /// As opened, then as `public_profiles` last said.
    var profile: FriendProfile
    var stats: ProfileStats?
    /// The first read has finished, whatever it found.
    private(set) var loaded = false
    /// A stats read has finished since I last became friends (or opened this as one).
    private(set) var statsLoaded = false
    /// The stats read failed and none were read before. A denied read is not a failure:
    /// it means no stats to show.
    private(set) var statsFailed = false

    init(profile: FriendProfile) {
        self.profile = profile
    }

    /// A read came back. A failed profile read (nil) keeps the card shown; a failed stats
    /// read keeps the last stats read.
    /// - Parameter statsRead: Nil when stats were not read: only a friend's are.
    mutating func apply(profile fresh: FriendProfile?, statsRead: Result<ProfileStats?, Error>?) {
        if let fresh, fresh != profile {
            profile = fresh
        }
        if let statsRead {
            switch statsRead {
            case .success(let value):
                stats = value
                statsFailed = false
            case .failure:
                statsFailed = stats == nil
            }
            statsLoaded = true
        }
        loaded = true
    }

    /// We just became friends: their stats can be read now, so they show as loading until
    /// they are.
    mutating func friendshipStarted() {
        statsLoaded = false
    }

    var statsDisplay: StatsDisplay {
        guard statsLoaded else { return .loading }
        if let stats, stats.nights > 0 {
            return .filled(stats)
        }
        return statsFailed ? .failed : .empty
    }

    /// The suggested row's own words ("Friends with @ana and 2 others", "3 friends in
    /// common"); nil when they were not suggested for mutual friends.
    @MainActor
    static func mutualLine(_ reason: PersonSuggestion.Reason?) -> String? {
        guard let reason, case .mutualFriends(let count, _) = reason, count > 0 else { return nil }
        return reason.subtitle
    }
}
