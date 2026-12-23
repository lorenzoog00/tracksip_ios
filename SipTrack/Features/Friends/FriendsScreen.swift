import SwiftUI

/// The lists a "See all" opens from the Friends screen.
nonisolated enum FriendsDestination: Hashable {
    case contacts
    case suggestions
    case friends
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
    @State private var showAddPhone = false
    @State private var destination: FriendsDestination?

    var body: some View {
        FriendsHost { snapshot, handlers in
            ScrollView {
                FriendsContent(
                    snapshot: snapshot, find: find, query: $query, handlers: handlers,
                    onShowCode: { showCode = true },
                    onShare: { showShare = true },
                    onAddPhone: { showAddPhone = true },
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
        .sheet(isPresented: $showAddPhone) {
            AddPhoneView { added in
                showAddPhone = false
                // The person has just asked for it: check now, asking for contacts first
                // if that was never asked.
                guard added else { return }
                Task { await find.phoneAdded() }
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

    private func openFriendsListIfAsked() {
        guard router.takeOpenFriends() else { return }
        destination = .friends
    }
}

/// Everything the Friends screen draws, from values: a snapshot of `FriendsStore`, the
/// find-friends store and what the rows do. It never touches `FriendsStore`, so the screen
/// can be drawn for a picture from made-up people.
struct FriendsContent: View {
    private let snapshot: FriendsSnapshot
    private let find: FindFriendsStore
    @Binding private var query: String
    private let handlers: FriendsRowHandlers
    private let onShowCode: () -> Void
    private let onShare: () -> Void
    private let onAddPhone: () -> Void
    private let onCheckContacts: () -> Void
    private let onSeeAll: (FriendsDestination) -> Void

    init(snapshot: FriendsSnapshot, find: FindFriendsStore, query: Binding<String>,
         handlers: FriendsRowHandlers, onShowCode: @escaping () -> Void, onShare: @escaping () -> Void,
         onAddPhone: @escaping () -> Void, onCheckContacts: @escaping () -> Void,
         onSeeAll: @escaping (FriendsDestination) -> Void) {
        self.snapshot = snapshot
        self.find = find
        _query = query
        self.handlers = handlers
        self.onShowCode = onShowCode
        self.onShare = onShare
        self.onAddPhone = onAddPhone
        self.onCheckContacts = onCheckContacts
        self.onSeeAll = onSeeAll
    }

    /// The contacts on Tracksip that are not friends yet.
    private var contactMatches: [FriendProfile] {
        guard let result = find.contactResult else { return [] }
        return FriendsLayout.contactMatches(result, snapshot: snapshot)
    }

    var body: some View {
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
                    PersonRow(request.profile, showsDecline: true, handlers: handlers)
                }
                ForEach(requests.outgoing, id: \.uid) { person in
                    PersonRow(person, handlers: handlers)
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
            if page.hasMore {
                DSSectionLabel(String(localized: "People you might know"), actionTitle: String(localized: "See all")) {
                    onSeeAll(.suggestions)
                }
            } else {
                DSSectionLabel(String(localized: "People you might know"))
            }
            DSListGroup {
                ForEach(page.shown) { suggestion in
                    PersonRow(suggestion.profile, detail: suggestion.subtitle, reason: suggestion.reason,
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
                        PersonRow(friend, isLive: snapshot.liveUids.contains(friend.uid), handlers: handlers)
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
