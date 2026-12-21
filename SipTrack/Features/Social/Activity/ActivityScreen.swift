import SwiftUI

/// The bell's list (`ActivityListContent`), from `ActivityStore`: a photo row opens the photo
/// (on the comment it was about), any other row the person, and a request is answered on
/// its row. What came in since the bell was last opened stays "New" until the list closes.
struct ActivityScreen: View {
    /// A request push's sender: their request is brought into view and pulses once.
    let highlightRequestFrom: String?
    /// Handed to the photos opened from here; the list itself never reads it.
    let photoFeed: FeedStore

    @EnvironmentObject private var activity: ActivityStore
    @EnvironmentObject private var friends: FriendsStore

    /// The photo pushed from its row.
    @State private var openedPhoto: ActivityPhotoTarget?
    /// The profile pushed from a friend row or a request.
    @State private var openedProfile: FriendProfile?

    init(highlightRequestFrom: String? = nil, photoFeed: FeedStore) {
        self.highlightRequestFrom = highlightRequestFrom
        self.photoFeed = photoFeed
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ActivityListContent(
                rows: ActivityListContent.rows(activity.rows, newIds: activity.newIds, friends: friends.friends,
                                           now: context.date),
                highlightRowId: highlightRequestFrom.flatMap {
                    ActivityFeed.requestRowId(in: activity.rows, username: $0)
                },
                actions: ActivityListContent.Actions(
                    open: open,
                    accept: { request in Task { await activity.accept(request) } },
                    decline: { request in Task { await activity.decline(request) } }
                )
            )
        }
        .background(DSColor.background.ignoresSafeArea())
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        // It keeps clear of the tab bar itself.
        .navigationDestination(item: $openedPhoto) { ActivityPhotoScreen(target: $0, photoFeed: photoFeed) }
        .navigationDestination(isPresented: $openedProfile.isPresent()) {
            if let openedProfile { FriendProfileScreen(profile: openedProfile).endsAboveAppTabBar() }
        }
        .onAppear { activity.beginViewing() }
        .onDisappear {
            // Under a photo or profile pushed from here the list is still open, so "New"
            // is still there on the way back.
            guard openedPhoto == nil, openedProfile == nil else { return }
            activity.endViewing()
        }
        .endsAboveAppTabBar()
    }

    /// A photo row opens the photo, on the comment it was about; any other row, the person.
    /// Either way the row counts as opened.
    private func open(_ row: ActivityRow) {
        switch row {
        case .item(let item):
            activity.markOpened(item.id)
            if let photo = item.photo {
                openedPhoto = ActivityPhotoTarget(
                    key: photo.key,
                    ownerName: photo.ownerName,
                    // A reaction row marks no comment.
                    commentId: item.kind == .reaction ? nil : item.commentId,
                    itemId: item.id
                )
            } else if let from = item.from {
                openedProfile = ActivityListContent.profile(uid: from, username: item.fromName ?? "", friends: friends.friends)
            }
        case .request(let request, _):
            openedProfile = friends.friends.first(where: { $0.uid == request.profile.uid }) ?? request.profile
        }
    }
}
