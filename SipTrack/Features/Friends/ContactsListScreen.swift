import SwiftUI

/// "See all" of From your contacts: everyone found, every contact to invite, a search by
/// name, and "Check again", the one way to spend the day's second check.
struct ContactsListScreen: View {
    @Environment(FindFriendsStore.self) private var find
    @State private var query = ""

    var body: some View {
        FriendsHost { snapshot, handlers in
            ScrollView {
                ContactsListContent(
                    snapshot: snapshot, find: find, query: $query, handlers: handlers,
                    onCheckAgain: { Task { await find.checkAgain() } }
                )
            }
            .background(DSColor.background)
            .scrollDismissesKeyboard(.immediately)
        }
        .navigationTitle("From your contacts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What the contacts list draws, from values.
struct ContactsListContent: View {
    private let snapshot: FriendsSnapshot
    private let find: FindFriendsStore
    @Binding private var query: String
    private let handlers: FriendsRowHandlers
    private let onCheckAgain: () -> Void

    init(snapshot: FriendsSnapshot, find: FindFriendsStore, query: Binding<String>,
         handlers: FriendsRowHandlers, onCheckAgain: @escaping () -> Void) {
        self.snapshot = snapshot
        self.find = find
        _query = query
        self.handlers = handlers
        self.onCheckAgain = onCheckAgain
    }

    private var isChecking: Bool {
        if case .checking = find.contacts { return true }
        return false
    }

    var body: some View {
        let matches = find.contactResult.map { FriendsLayout.contactMatches($0, snapshot: snapshot) } ?? []
        let people = FriendsLayout.filter(people: matches, query: query)
        let invites = FriendsLayout.filter(contacts: find.invitable(), query: query)
        VStack(alignment: .leading, spacing: 0) {
            DSSearchField(text: $query, prompt: "Search contacts")
                .autocorrectionDisabled()
                .submitLabel(.search)
            if people.isEmpty && invites.isEmpty {
                nothingToList
            }
            if !people.isEmpty {
                DSSectionLabel("On Tracksip")
                DSListGroup {
                    ForEach(people, id: \.uid) { person in
                        PersonRow(person, detail: PersonSuggestion.Reason.contact.subtitle, reason: .contact,
                                  handlers: handlers)
                    }
                }
            }
            if !invites.isEmpty {
                DSSectionLabel("Invite")
                inviteRows(invites)
            }
            checkAgain
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.top, DSSpacing.xs)
        .padding(.bottom, DSSpacing.l)
    }

    @ViewBuilder
    private var nothingToList: some View {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty {
            DSEmptyState(title: "No contacts match \"\(typed)\".")
        } else if find.contactsReadFailed {
            DSEmptyState(title: "Couldn't read your contacts")
        } else {
            DSEmptyState(title: "None of your contacts are here yet")
        }
    }

    /// An address book can hold thousands of people, so these rows are built as they come
    /// into view; a `DSListGroup` builds all of its rows at once.
    private func inviteRows(_ invites: [ContactEntry]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(invites) { entry in
                if entry.id != invites.first?.id {
                    DSSeparator()
                }
                ContactInviteRow(entry, isInvited: find.invitedIDs.contains(entry.id),
                                 canInvite: snapshot.myUsername != nil) {
                    handlers.invite(entry)
                }
            }
        }
        .background(DSColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    private var checkAgain: some View {
        VStack(spacing: DSSpacing.xs) {
            Button(isChecking ? "Checking…" : "Check again", action: onCheckAgain)
                .buttonStyle(.dsSecondary)
                .disabled(isChecking)
            if find.checkAgainFailed {
                Text("Couldn't check your contacts. Try again.")
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.danger)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            } else if find.checkAgainLimited {
                Text("You've already checked today. Try again tomorrow.")
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.top, DSSpacing.l)
    }
}
