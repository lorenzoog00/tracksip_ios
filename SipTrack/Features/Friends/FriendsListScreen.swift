import SwiftUI

/// "See all" of Your friends, and what Settings → Friends opens: every friend, live first,
/// with a swipe that removes; then the people I blocked, each with "Unblock". It sits in
/// its own `FriendsHost`, so its confirmations work wherever it is pushed from.
struct FriendsListScreen: View {
    var body: some View {
        FriendsHost { snapshot, handlers in
            FriendsListContent(snapshot: snapshot, handlers: handlers)
        }
        .navigationTitle("Your friends")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What the friends list draws, from values. A `List`, for the swipe.
struct FriendsListContent: View {
    let snapshot: FriendsSnapshot
    let handlers: FriendsRowHandlers
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let friends = FriendsLayout.orderedFriends(snapshot.friends, liveUids: snapshot.liveUids)
        List {
            Section {
                if friends.isEmpty {
                    DSListRow(String(localized: "No friends yet"), subtitle: Text("Find someone to add."))
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(DSColor.surface)
                }
                ForEach(friends, id: \.uid) { friend in
                    PersonRow(profile: friend, isLive: snapshot.liveUids.contains(friend.uid), handlers: handlers)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(DSColor.surface)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            // No destructive role: it takes the row away on the tap, and
                            // this only asks. The red is the one the role gives.
                            Button("Remove") {
                                handlers.remove(friend)
                            }
                            .tint(.red)
                            .disabled(handlers.isBusy(friend))
                        }
                }
            } header: {
                header(String(localized: "Your friends · \(friends.count)"))
            }
            if !snapshot.blocked.isEmpty {
                Section {
                    ForEach(snapshot.blocked, id: \.uid) { person in
                        blockedRow(person)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(DSColor.surface)
                    }
                } header: {
                    header(String(localized: "Blocked · \(snapshot.blocked.count)"))
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DSColor.background)
        .animation(reduceMotion ? nil : DSMotion.travel, value: [friends, snapshot.blocked].map { $0.map(\.uid) })
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .dsText(.caption, color: DSColor.textSecondary)
    }

    private func blockedRow(_ person: FriendProfile) -> some View {
        DSListRow(FriendsLayout.rowTitle(person),
                  subtitle: FriendsLayout.rowDetail(person, detail: nil).map { Text(verbatim: $0) },
                  titleWeight: .semibold) {
            DSAvatar(name: person.name ?? person.username, colorHex: person.avatarColor,
                     photoURL: person.photoURL)
        } trailing: {
            Button("Unblock") {
                handlers.unblock(person)
            }
            .buttonStyle(.dsPill)
            .disabled(handlers.isBusy(person))
        }
    }
}
