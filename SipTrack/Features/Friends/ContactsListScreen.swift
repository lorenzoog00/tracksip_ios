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
    let snapshot: FriendsSnapshot
    let find: FindFriendsStore
    @Binding var query: String
    let handlers: FriendsRowHandlers
    let onCheckAgain: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isChecking: Bool {
        if case .checking = find.contacts { true } else { false }
    }

    var body: some View {
        let matches = find.contactResult.map { FriendsLayout.contactMatches($0, snapshot: snapshot) } ?? []
        let people = FriendsLayout.filter(people: matches, query: query)
        let invites = FriendsLayout.filter(contacts: find.invitable(), query: query)
        VStack(alignment: .leading, spacing: 0) {
            DSSearchField(text: $query, prompt: String(localized: "Search contacts"))
                .autocorrectionDisabled()
                .submitLabel(.search)
            if people.isEmpty && invites.isEmpty {
                nothingToList
            }
            if !people.isEmpty {
                DSSectionLabel(String(localized: "On Tracksip"))
                DSListGroup {
                    ForEach(people, id: \.uid) { person in
                        PersonRow(profile: person, detail: PersonSuggestion.Reason.contact.subtitle, reason: .contact,
                                  handlers: handlers)
                    }
                }
            }
            if !invites.isEmpty {
                DSSectionLabel(String(localized: "Invite"))
                inviteRows(invites)
            }
            checkAgain
        }
        // A check begins or ends: its button, the line under it, and whoever it found.
        .animation(reduceMotion ? nil : DSMotion.travel, value: find.contacts)
        .dsScreenColumn()
    }

    @ViewBuilder
    private var nothingToList: some View {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty {
            DSEmptyState(title: String(localized: "No contacts match \"\(typed)\"."))
        } else if find.contactsReadFailed {
            DSEmptyState(title: String(localized: "Couldn't read your contacts"))
        } else {
            DSEmptyState(title: String(localized: "None of your contacts are here yet"))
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
                ContactInviteRow(entry: entry, isInvited: find.invitedIDs.contains(entry.id),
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
                .contentTransition(.opacity)
                .disabled(isChecking)
            if find.checkAgainFailed {
                Text("Couldn't check your contacts. Try again.")
                    .dsText(.footnote, color: DSColor.danger)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            } else if find.checkAgainLimited {
                Text("You've already checked today. Try again tomorrow.")
                    .dsText(.footnote, color: DSColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.top, DSSpacing.l)
    }
}
