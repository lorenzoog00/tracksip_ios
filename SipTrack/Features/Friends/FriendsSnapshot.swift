import Foundation

/// What `FriendsStore` knows at one moment, as plain values: me, my friends, the requests
/// both ways, who I blocked and who is out right now. The Friends screen is drawn from one
/// of these, so it can be drawn (and its rules tested) without a store or Firebase.
nonisolated struct FriendsSnapshot: Equatable {
    /// The signed-in account; nil signed out.
    var myUid: String?
    /// My social profile; nil without a username, or before it has loaded.
    var me: FriendProfile?
    /// The profile has answered, so a missing `me` means "no username", not "not yet".
    var profileLoaded: Bool
    var friends: [FriendProfile]
    /// Requests sent to me, each with when.
    var incoming: [PendingRequest]
    /// The people I sent a request to.
    var outgoing: [FriendProfile]
    /// The people I blocked whose profile has loaded.
    var blocked: [FriendProfile]
    /// Everyone I blocked, loaded or not.
    var blockedUids: Set<String>
    /// The friends with a night running now.
    var liveUids: Set<String>

    var myUsername: String? { me?.username }

    /// `blockedUids` always holds the people in `blocked`, whatever else is passed.
    init(myUid: String? = nil, me: FriendProfile? = nil, profileLoaded: Bool = true,
         friends: [FriendProfile] = [], incoming: [PendingRequest] = [],
         outgoing: [FriendProfile] = [], blocked: [FriendProfile] = [],
         blockedUids: Set<String> = [], liveUids: Set<String> = []) {
        self.myUid = myUid
        self.me = me
        self.profileLoaded = profileLoaded
        self.friends = friends
        self.incoming = incoming
        self.outgoing = outgoing
        self.blocked = blocked
        self.blockedUids = blockedUids.union(blocked.map(\.uid))
        self.liveUids = liveUids
    }
}

extension FriendsStore {
    /// The store as it stands. "Live" is worked out here, from the friends' nights: no
    /// profile carries it.
    func snapshot(now: Date) -> FriendsSnapshot {
        let live = feed.filter { $0.night.isLive(now: now) }.map { $0.profile.uid }
        return FriendsSnapshot(
            myUid: currentUid, me: myProfile, profileLoaded: profileLoaded,
            friends: friends, incoming: incomingRequests, outgoing: outgoing,
            blocked: blocked, blockedUids: blockedUidSet, liveUids: Set(live)
        )
    }
}
