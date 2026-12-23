import SwiftUI
import UIKit

/// "From your contacts" on the Friends screen: one row that says what is missing (a number,
/// a check, the permission), or the people found and the first contacts to invite.
struct ContactsSection: View {
    private let state: FindFriendsStore.ContactsState
    private let matches: [FriendProfile]
    private let invitable: [ContactEntry]
    private let invitedIDs: Set<String>
    private let canInvite: Bool
    private let contactsReadFailed: Bool
    private let handlers: FriendsRowHandlers
    private let onAddPhone: () -> Void
    private let onCheck: () -> Void
    private let onSeeAll: () -> Void
    @Environment(\.openURL) private var openURL

    /// - Parameters:
    ///   - matches: The contacts on Tracksip that are not friends yet.
    ///   - invitable: The contacts that are not on Tracksip, by name.
    ///   - canInvite: False without a username: the invite text carries it.
    init(state: FindFriendsStore.ContactsState, matches: [FriendProfile], invitable: [ContactEntry],
         invitedIDs: Set<String>, canInvite: Bool, contactsReadFailed: Bool,
         handlers: FriendsRowHandlers, onAddPhone: @escaping () -> Void,
         onCheck: @escaping () -> Void, onSeeAll: @escaping () -> Void) {
        self.state = state
        self.matches = matches
        self.invitable = invitable
        self.invitedIDs = invitedIDs
        self.canInvite = canInvite
        self.contactsReadFailed = contactsReadFailed
        self.handlers = handlers
        self.onAddPhone = onAddPhone
        self.onCheck = onCheck
        self.onSeeAll = onSeeAll
    }

    /// A check's answer is on screen, also while a new check is out.
    private var showsResult: Bool {
        switch state {
        case .done:
            return true
        case .checking(let showing):
            return showing != nil
        case .needsPhone, .ready, .denied, .limitReached, .failed:
            return false
        }
    }

    var body: some View {
        if showsResult {
            // The full list is also where "Check again" is.
            DSSectionLabel(String(localized: "From your contacts"), actionTitle: String(localized: "See all"), action: onSeeAll)
        } else {
            DSSectionLabel(String(localized: "From your contacts"))
        }
        DSListGroup {
            if showsResult {
                result
            } else {
                status
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch state {
        case .needsPhone:
            Button(action: onAddPhone) {
                DSListRow(String(localized: "Find friends from your contacts"), subtitle: Text("Add your number first"),
                          accessory: .chevron)
            }
            .buttonStyle(.dsListRow)
        case .ready:
            DSListRow(String(localized: "Find friends from your contacts"),
                      subtitle: Text("Only phone numbers are checked, and nothing is stored on our servers."),
                      subtitleLineLimit: nil, trailing: {
                Button("Check", action: onCheck)
                    .buttonStyle(.dsPill)
            })
        case .denied:
            DSListRow(String(localized: "Contacts are off"),
                      subtitle: Text("Turn them on in Settings to find friends who already use it."),
                      subtitleLineLimit: nil, trailing: {
                Button("Open Settings") {
                    if let settings = URL(string: UIApplication.openSettingsURLString) {
                        openURL(settings)
                    }
                }
                .buttonStyle(.dsPill)
            })
        case .checking:
            DSListRow(String(localized: "Checking your contacts…"), leading: {
                ProgressView()
                    .tint(DSColor.textSecondary)
            })
        case .limitReached:
            DSListRow(String(localized: "You've already checked today"), subtitle: Text("Your results will be here tomorrow."),
                      subtitleLineLimit: nil)
        case .failed:
            DSListRow(String(localized: "Couldn't check your contacts"), trailing: {
                Button("Try again", action: onCheck)
                    .buttonStyle(.dsPill)
            })
        case .done:
            EmptyView()
        }
    }

    @ViewBuilder
    private var result: some View {
        let people = FriendsLayout.page(matches, limit: FriendsLayout.contactMatchRows).shown
        let invites = FriendsLayout.page(invitable, limit: FriendsLayout.inviteRows).shown
        if people.isEmpty {
            DSListRow(String(localized: "None of your contacts are here yet"))
        }
        ForEach(people, id: \.uid) { person in
            PersonRow(person, detail: PersonSuggestion.Reason.contact.subtitle, reason: .contact,
                      handlers: handlers)
        }
        ForEach(invites) { entry in
            ContactInviteRow(entry, isInvited: invitedIDs.contains(entry.id), canInvite: canInvite) {
                handlers.invite(entry)
            }
        }
        if invitable.isEmpty && contactsReadFailed {
            DSListRow(String(localized: "Couldn't read your contacts"))
        }
    }
}
