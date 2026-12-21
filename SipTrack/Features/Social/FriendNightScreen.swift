import SwiftUI

/// One friend's shared night, pushed from their profile, the feed or a photo: kept up to
/// date from `FriendsStore` every 30 s.
struct FriendNightScreen: View {
    @EnvironmentObject private var friends: FriendsStore
    let item: FeedItem

    /// The store's copy only: a removed friend, deleted night or incognito switch drops it.
    /// Looked up by night (owner and start), so a new night by the same friend leaves the
    /// one opened on screen (through its ended copy) until it expires.
    private var current: FeedItem? {
        friends.myNights.first(where: { $0.key == item.key })
            ?? friends.feed.first(where: { $0.key == item.key })
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            FriendNightContent(night: current.flatMap { item in
                item.night.expiresAt > context.date ? FriendNightSummary(item, now: context.date) : nil
            })
        }
        .background(DSColor.background.ignoresSafeArea())
        .navigationTitle("@\(item.profile.username)")
        .navigationBarTitleDisplayMode(.inline)
    }
}
