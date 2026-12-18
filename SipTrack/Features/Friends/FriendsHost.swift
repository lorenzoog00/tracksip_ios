import MessageUI
import SwiftUI

/// What the rows of the Friends screens ask for when they are touched. `FriendsHost` answers
/// with the stores; a picture of a screen answers with nothing.
struct FriendsRowHandlers {
    /// Where I stand with this person, changed on the tap, before the server answers.
    var rowState: (String) -> PendingFriendActions.RowState
    /// An action on this person is out: their buttons wait.
    var isBusy: (FriendProfile) -> Bool
    /// The row's button: Add, Accept, or Pending (which asks before it cancels).
    var act: (FriendRowAction, FriendProfile) -> Void
    var decline: (FriendProfile) -> Void
    var unblock: (FriendProfile) -> Void
    /// Opens the profile. The reason is why the person was suggested, if they were.
    var open: (FriendProfile, PersonSuggestion.Reason?) -> Void
    var report: (FriendProfile) -> Void
    var block: (FriendProfile) -> Void
    var remove: (FriendProfile) -> Void
    var invite: (ContactEntry) -> Void

    /// Handlers that do nothing, for drawing a screen without its stores.
    static func inert(rowState: @escaping (String) -> PendingFriendActions.RowState = { _ in .add })
        -> FriendsRowHandlers {
        FriendsRowHandlers(
            rowState: rowState, isBusy: { _ in false }, act: { _, _ in }, decline: { _ in },
            unblock: { _ in }, open: { _, _ in }, report: { _ in }, block: { _ in },
            remove: { _ in }, invite: { _ in }
        )
    }
}

/// Connects a Friends screen to the stores. It reads `FriendsStore` as a snapshot, turns
/// the rows' taps into calls, and owns what those taps present: the Report, Block and
/// Remove confirmations, "Cancel request?", the invite going out, and the profile a row
/// opens. Each screen that lists people sits in one, so each works wherever it is pushed.
struct FriendsHost<Content: View>: View {
    @EnvironmentObject private var friends: FriendsStore
    @Environment(FindFriendsStore.self) private var find
    @Environment(InviteEnvironment.self) private var invites
    @StateObject private var coordinator = FriendActionCoordinator()
    @State private var opened: OpenedProfile?
    @State private var cancelTarget: FriendProfile?
    @State private var messageDraft: MessageDraft?
    @State private var shareDraft: ShareDraft?
    private let content: (FriendsSnapshot, FriendsRowHandlers) -> Content

    init(@ViewBuilder content: @escaping (FriendsSnapshot, FriendsRowHandlers) -> Content) {
        self.content = content
    }

    /// A profile opened from a row, with why the person was suggested (nil from a search).
    private struct OpenedProfile {
        let profile: FriendProfile
        let reason: PersonSuggestion.Reason?
    }

    /// An invite going out through the Messages composer.
    private struct MessageDraft: Identifiable {
        let id = UUID()
        let uid: String
        let entry: ContactEntry
        let recipient: String
        let body: String
    }

    /// An invite going out through the share sheet: no WhatsApp and no Messages.
    private struct ShareDraft: Identifiable {
        let id = UUID()
        let text: String
    }

    var body: some View {
        content(friends.snapshot(now: Date()), handlers)
            .friendActionDialogs(coordinator)
            .confirmationDialog("Cancel request?", isPresented: cancelBinding, titleVisibility: .visible,
                                presenting: cancelTarget) { profile in
                Button("Cancel request", role: .destructive) {
                    run(.pending, on: profile)
                }
                Button("Keep request", role: .cancel) {}
            }
            .sheet(item: $messageDraft) { draft in
                MessageComposer(recipient: draft.recipient, body: draft.body) { result in
                    messageDraft = nil
                    // Only a text that was sent counts as an invite.
                    if result == .sent { find.markInvited(draft.entry, by: draft.uid) }
                }
                .ignoresSafeArea()
            }
            .sheet(item: $shareDraft) { draft in
                ShareSheet(items: [draft.text])
            }
            .navigationDestination(isPresented: openedBinding) {
                if let opened {
                    FriendProfileScreen(profile: opened.profile, suggestion: opened.reason)
                        .endsAboveAppTabBar()
                }
            }
    }

    private var openedBinding: Binding<Bool> {
        Binding(
            get: { opened != nil },
            set: { if !$0 { opened = nil } }
        )
    }

    private var cancelBinding: Binding<Bool> {
        Binding(
            get: { cancelTarget != nil },
            set: { if !$0 { cancelTarget = nil } }
        )
    }

    private var handlers: FriendsRowHandlers {
        FriendsRowHandlers(
            rowState: { uid in friends.rowState(for: uid) },
            // Held from the tap until the listener shows the change, so no second tap.
            isBusy: { profile in coordinator.isBusy(profile) || friends.pending.isPending(profile.uid) },
            act: { action, profile in act(action, on: profile) },
            decline: { profile in
                coordinator.run(profile, failure: "Couldn't decline request") {
                    try await friends.respond(to: profile.uid, accept: false)
                }
            },
            unblock: { profile in
                coordinator.run(profile, failure: "Couldn't unblock") {
                    try await friends.unblock(profile.uid)
                }
            },
            open: { profile, reason in opened = OpenedProfile(profile: profile, reason: reason) },
            report: { profile in coordinator.reportTarget = profile },
            block: { profile in coordinator.blockTarget = profile },
            remove: { profile in coordinator.removeTarget = profile },
            invite: { entry in invite(entry) }
        )
    }

    private func act(_ action: FriendRowAction, on profile: FriendProfile) {
        switch action {
        case .add, .accept:
            run(action, on: profile)
        case .pending:
            // A stray tap does not take the request back: it asks first.
            cancelTarget = profile
        case .open:
            opened = OpenedProfile(profile: profile, reason: nil)
        }
    }

    /// The row flips at once (`FriendsStore.pending`); a failure flips it back and the
    /// coordinator shows the error.
    private func run(_ action: FriendRowAction, on profile: FriendProfile) {
        coordinator.run(profile, failure: action.failureTitle) {
            try await action.perform(on: profile.uid, with: friends)
        }
    }

    /// WhatsApp when it is installed, else the Messages composer, else the share sheet,
    /// with the same text. "Invited" is recorded once WhatsApp opens (iOS cannot confirm a
    /// WhatsApp send) or the composer reports sent; the share sheet records nothing.
    private func invite(_ entry: ContactEntry) {
        // The invite text carries my username; without one there is nothing to send.
        guard let uid = friends.currentUid,
              let username = friends.myProfile?.username,
              let phone = entry.phones.first else { return }
        let message = Invite.message(username: username, spanish: InviteEnvironment.writesSpanish)
        let whatsApp = invites.canOpenWhatsApp() ? Invite.whatsAppURL(phone: phone, message: message) : nil
        switch InviteChannel.choose(canOpenWhatsApp: whatsApp != nil, canSendText: invites.canSendText()) {
        case .whatsApp:
            guard let whatsApp else { return }
            Task {
                if await invites.open(whatsApp) {
                    find.markInvited(entry, by: uid)
                }
            }
        case .messages:
            messageDraft = MessageDraft(uid: uid, entry: entry, recipient: phone, body: message)
        case .share:
            shareDraft = ShareDraft(text: message)
        }
    }
}
