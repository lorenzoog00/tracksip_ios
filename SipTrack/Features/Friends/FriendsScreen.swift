import SwiftUI

/// The lists a "See all" opens from the Friends screen.
nonisolated enum FriendsDestination: Hashable {
    case contacts
    case suggestions
    case friends
}

/// The sheet that adds a number, and the contacts check a new number is owed.
nonisolated struct AddPhoneSheet {
    var isUp = false
    var owesCheck = false

    /// True once for each number added, and only with the sheet gone. One swiped away while
    /// its code was being confirmed is already gone when the number comes.
    mutating func takeCheck() -> Bool {
        guard owesCheck, !isUp else { return false }
        owesCheck = false
        return true
    }
}

/// Friends, the root of the Search tab: search, invite, requests, contacts, people you
/// might know and your friends on one screen. It only connects `FriendsContent` to the
/// stores and presents what the screen opens.
struct FriendsScreen: View {
    @Environment(FindFriendsStore.self) private var find
    @Environment(InviteEnvironment.self) private var invites
    @Environment(Router.self) private var router
    @State private var query = ""
    @State private var showCode = false
    @State private var showShare = false
    @State private var phoneSheet = AddPhoneSheet()
    @State private var destination: FriendsDestination?

    var body: some View {
        FriendsHost { snapshot, handlers in
            ScrollView {
                FriendsContent(
                    snapshot: snapshot, find: find, query: $query, handlers: handlers,
                    onShowCode: { showCode = true },
                    onShare: { showShare = true },
                    onAddPhone: { phoneSheet.isUp = true },
                    onCheckContacts: { Task { await find.checkContacts() } },
                    onSeeAll: { destination = $0 }
                )
            }
            .background(DSColor.background)
            .scrollDismissesKeyboard(.immediately)
            // Suggestions only: a contacts check has its own button.
            .refreshable { await find.refresh() }
            .sheet(isPresented: $showCode) {
                if let me = snapshot.me {
                    YourCodeSheet(profile: me, copy: invites.copy)
                }
            }
            .sheet(isPresented: $showShare) {
                if let username = snapshot.myUsername {
                    ShareSheet(items: [Invite.message(username: username, spanish: InviteEnvironment.writesSpanish)])
                }
            }
        }
        .sheet(isPresented: $phoneSheet.isUp, onDismiss: checkContactsIfOwed) {
            AddPhoneView { added in
                phoneSheet.owesCheck = added
                checkContactsIfOwed()
                phoneSheet.isUp = false
            }
        }
        .navigationDestination(item: $destination) { destination in
            switch destination {
            case .contacts:
                ContactsListScreen()
                    .endsAboveAppTabBar()
            case .suggestions:
                SuggestionsListScreen()
                    .endsAboveAppTabBar()
            case .friends:
                FriendsListScreen()
                    .endsAboveAppTabBar()
            }
        }
        .navigationTitle("Friends")
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: query) { _, typed in
            find.queryChanged(typed)
        }
        .task {
            // The store outlives this screen: a search left in it when the tab's stack was
            // rebuilt would show its results under an empty field.
            if query.isEmpty { find.queryChanged("") }
            await find.appeared()
        }
        // A tapped friends push: the full list, over this screen.
        .onAppear(perform: openFriendsListIfAsked)
        .onChange(of: router.pendingOpenFriends) { _, _ in openFriendsListIfAsked() }
    }

    /// The person has just asked for it: check now, asking for contacts first if that was
    /// never asked.
    private func checkContactsIfOwed() {
        guard phoneSheet.takeCheck() else { return }
        Task { await find.phoneAdded() }
    }

    private func openFriendsListIfAsked() {
        guard router.takeOpenFriends() else { return }
        destination = .friends
    }
}

/// Everything the Friends screen draws, from values: a snapshot of `FriendsStore`, the
/// find-friends store and what the rows do. It never touches `FriendsStore`, so the screen
/// can be drawn for a picture from made-up people.
struct FriendsContent: View {
    let snapshot: FriendsSnapshot
    let find: FindFriendsStore
    @Binding var query: String
    let handlers: FriendsRowHandlers
    let onShowCode: () -> Void
    let onShare: () -> Void
    let onAddPhone: () -> Void
    let onCheckContacts: () -> Void
    let onSeeAll: (FriendsDestination) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The contacts on Tracksip that are not friends yet.
    private var contactMatches: [FriendProfile] {
        guard let result = find.contactResult else { return [] }
        return FriendsLayout.contactMatches(result, snapshot: snapshot)
    }

    /// The rows that come and go without the snapshot or the contacts check changing: a
    /// request leaves on the tap, and the suggestions and the contacts to invite load later.
    private var lateRows: [[String]] {
        let requests = FriendsLayout.requests(snapshot, rowState: handlers.rowState)
        return [requests.incoming.map(\.profile.uid), requests.outgoing.map(\.uid), find.suggestions.map(\.id),
                find.invitable().prefix(FriendsLayout.inviteRows).map(\.id)]
    }

    var body: some View {
        // On the page, not on a section: the sections under the one that changed slide too.
        // Nothing here follows the typing, so a search's rows still swap at once.
        let makingRoom = reduceMotion ? nil : DSMotion.travel
        VStack(alignment: .leading, spacing: 0) {
            Text("Friends")
                .dsText(.largeTitle, color: DSColor.textPrimary)
                .padding(.bottom, DSSpacing.s)
                .accessibilityAddTraits(.isHeader)
            DSSearchField(text: $query, prompt: String(localized: "Search by username"))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if find.isSearching {
                FriendsSearchResults(state: find.search, handlers: handlers)
            } else {
                inviteRow
                if snapshot.profileLoaded {
                    requestsSection
                    ContactsSection(
                        state: find.contacts, matches: contactMatches, invitable: find.invitable(),
                        invitedIDs: find.invitedIDs, canInvite: snapshot.myUsername != nil,
                        contactsReadFailed: find.contactsReadFailed, handlers: handlers,
                        onAddPhone: onAddPhone, onCheck: onCheckContacts,
                        onSeeAll: { onSeeAll(.contacts) }
                    )
                    suggestionsSection
                    friendsSection
                } else {
                    placeholderRows
                }
            }
        }
        .animation(makingRoom, value: snapshot)
        .animation(makingRoom, value: find.contacts)
        .animation(makingRoom, value: lateRows)
        .animation(DSMotion.fade, value: find.isSearching)
        .padding(.horizontal, DSSpacing.m)
        .padding(.bottom, DSSpacing.l)
    }

    /// Touching the row opens the code; "Share" goes straight to the share sheet.
    private var inviteRow: some View {
        DSListGroup {
            Button(action: onShowCode) {
                DSListRow(String(localized: "Invite friends"), subtitle: Text("Link and QR code"), titleWeight: .semibold) {
                    DSIconTile(systemName: "qrcode", style: .inverted)
                } trailing: {
                    Button("Share", action: onShare)
                        .buttonStyle(.dsPill(.primary))
                }
            }
            .buttonStyle(.dsListRow)
            // Both carry my username: there is nothing to share before I have one.
            .disabled(snapshot.myUsername == nil)
        }
        .padding(.top, DSSpacing.s)
    }

    /// The requests sent to me, each with Accept and an X, then the ones I sent.
    @ViewBuilder
    private var requestsSection: some View {
        let requests = FriendsLayout.requests(snapshot, rowState: handlers.rowState)
        if !requests.incoming.isEmpty || !requests.outgoing.isEmpty {
            DSSectionLabel(String(localized: "Requests · \(requests.incoming.count + requests.outgoing.count)"))
            DSListGroup {
                ForEach(requests.incoming, id: \.profile.uid) { request in
                    PersonRow(profile: request.profile, showsDecline: true, handlers: handlers)
                }
                ForEach(requests.outgoing, id: \.uid) { person in
                    PersonRow(profile: person, handlers: handlers)
                }
            }
        }
    }

    @ViewBuilder
    private var suggestionsSection: some View {
        let suggested = FriendsLayout.suggestions(find.suggestions, snapshot: snapshot,
                                                  contactMatches: contactMatches)
        let page = FriendsLayout.page(suggested, limit: FriendsLayout.suggestionRows)
        if !suggested.isEmpty {
            page.hasMore
                ? DSSectionLabel(String(localized: "People you might know"), actionTitle: String(localized: "See all"),
                                 action: { onSeeAll(.suggestions) })
                : DSSectionLabel(String(localized: "People you might know"))
            DSListGroup {
                ForEach(page.shown) { suggestion in
                    PersonRow(profile: suggestion.profile, detail: suggestion.subtitle, reason: suggestion.reason,
                              handlers: handlers)
                }
            }
        }
    }

    /// Live first, then by username. The full list is also where blocked people are.
    @ViewBuilder
    private var friendsSection: some View {
        let ordered = FriendsLayout.orderedFriends(snapshot.friends, liveUids: snapshot.liveUids)
        let page = FriendsLayout.page(ordered, limit: FriendsLayout.friendRows)
        if FriendsLayout.showsNoFriends(snapshot) {
            DSEmptyState(systemImage: "person.2", title: String(localized: "No friends yet"),
                         message: String(localized: "Invite the people you go out with.")) {
                Button("Invite friends", action: onShowCode)
                    .buttonStyle(.dsPrimary)
                    .disabled(snapshot.myUsername == nil)
            }
        } else if !ordered.isEmpty || !snapshot.blocked.isEmpty {
            DSSectionLabel(String(localized: "Your friends · \(ordered.count)"), actionTitle: String(localized: "See all")) {
                onSeeAll(.friends)
            }
            if !page.shown.isEmpty {
                DSListGroup {
                    ForEach(page.shown, id: \.uid) { friend in
                        PersonRow(profile: friend, isLive: snapshot.liveUids.contains(friend.uid), handlers: handlers)
                    }
                }
            }
        }
    }

    /// While the profile has not answered: rows with nothing in them yet.
    private var placeholderRows: some View {
        DSListGroup {
            ForEach(0..<3, id: \.self) { _ in
                DSListRow("Someone's name", subtitle: Text(verbatim: "@username"), titleWeight: .semibold,
                          leading: {
                    DSAvatar(name: "", colorHex: "")
                })
            }
        }
        .redacted(reason: .placeholder)
        .padding(.top, DSSpacing.m)
        .accessibilityHidden(true)
    }
}
