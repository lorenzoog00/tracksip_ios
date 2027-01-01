import SwiftUI

/// A friend a push or a row of the bell opened: their night while it is shown, else them.
enum OpenedFriend {
    case profile(FriendProfile), night(FeedItem)

    /// `key` while `feed` still shows it.
    static func night(_ key: NightKey, in feed: [FeedItem], now: Date = Date()) -> OpenedFriend? {
        feed.first { $0.key == key && $0.night.expiresAt > now }.map { .night($0) }
    }

    @ViewBuilder var screen: some View {
        switch self {
        case .profile(let profile): FriendProfileScreen(profile: profile).endsAboveAppTabBar()
        case .night(let item): FriendNightScreen(item: item).endsAboveAppTabBar()
        }
    }
}

/// The bell's list (`ActivityListContent`), from `ActivityStore`: a photo row opens the photo
/// (on the comment it was about), a night of mine its recap, a friend's night that night while
/// it is on, a contact who joined the sheet to add them, any other row the person, and a
/// request is answered on its row. What came in
/// since the bell was last opened stays "New" until the list closes.
struct ActivityScreen: View {
    /// A request push's sender: their request is brought into view and pulses once.
    let highlightRequestFrom: String?
    /// Handed to the photos opened from here; the list itself never reads it.
    let photoFeed: FeedStore

    @EnvironmentObject private var activity: ActivityStore
    @EnvironmentObject private var friends: FriendsStore
    @Environment(Router.self) private var router

    /// The photo pushed from its row.
    @State private var openedPhoto: ActivityPhotoTarget?
    /// The person, or their night, pushed from a row about them.
    @State private var openedFriend: OpenedFriend?
    /// The username of a contact to add, from their row.
    @State private var addingContact: String?

    init(highlightRequestFrom: String? = nil, photoFeed: FeedStore) {
        self.highlightRequestFrom = highlightRequestFrom
        self.photoFeed = photoFeed
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ActivityListContent(
                rows: ActivityListContent.rows(activity.rows, newIds: activity.newIds, friends: friends.friends,
                                               liveNights: Set(friends.feed.filter { $0.night.isLive(now: context.date) }.map(\.key)),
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
        .navigationDestination(isPresented: $openedFriend.isPresent()) { openedFriend?.screen }
        .sheet(isPresented: $addingContact.isPresent()) { addingContact.map(AddFriendSheet.init(username:)) }
        .onAppear { activity.beginViewing() }
        .onDisappear {
            // Under a photo or profile pushed from here the list is still open, so "New"
            // is still there on the way back.
            guard openedPhoto == nil, openedFriend == nil else { return }
            activity.endViewing()
        }
        .endsAboveAppTabBar()
    }

    /// Opens what the row is about. The row counts as opened.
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
            } else if item.kind == .contact, !friends.friends.contains(where: { $0.uid == item.from }) {
                addingContact = item.fromName
            } else if let from = item.from {
                openedFriend = item.night.flatMap { OpenedFriend.night($0, in: friends.feed) } ?? .profile(
                    ActivityListContent.profile(uid: from, username: item.fromName ?? "", friends: friends.friends))
            }
        case .request(let request, _):
            openedFriend = .profile(friends.friends.first(where: { $0.uid == request.profile.uid }) ?? request.profile)
        case .moment(let moment):
            activity.markMomentOpened(eventId: moment.eventId)
            router.open(.morningRecap(eventId: moment.eventId))
        }
    }
}
