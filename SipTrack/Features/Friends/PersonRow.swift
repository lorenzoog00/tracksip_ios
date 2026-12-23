import SwiftUI

/// The one row for a person, in every list of the Friends screens: avatar, name, a second
/// line, and the button `FriendRowAction` gives for where I stand with them. Touching the
/// row opens their profile; holding it offers Report and Block, and Remove friend for a
/// friend.
struct PersonRow: View {
    private let profile: FriendProfile
    private let detail: String?
    private let isLive: Bool
    private let reason: PersonSuggestion.Reason?
    private let showsDecline: Bool
    private let handlers: FriendsRowHandlers

    /// - Parameters:
    ///   - detail: What goes after the @username on the second line: "In your contacts".
    ///   - isLive: The person has a night running now.
    ///   - reason: Why the person is suggested, for the profile the row opens.
    ///   - showsDecline: A request sent to me: an X beside "Accept".
    init(_ profile: FriendProfile, detail: String? = nil, isLive: Bool = false,
         reason: PersonSuggestion.Reason? = nil, showsDecline: Bool = false,
         handlers: FriendsRowHandlers) {
        self.profile = profile
        self.detail = detail
        self.isLive = isLive
        self.reason = reason
        self.showsDecline = showsDecline
        self.handlers = handlers
    }

    private var action: FriendRowAction {
        FriendRowAction(handlers.rowState(profile.uid))
    }

    var body: some View {
        Button {
            handlers.open(profile, reason)
        } label: {
            DSListRow(FriendsLayout.rowTitle(profile), subtitle: subtitle, titleWeight: .semibold,
                      subtitleLineLimit: detail == nil ? 1 : 2,
                      accessory: action == .open ? .chevron : .none) {
                DSAvatar(name: profile.name ?? profile.username, colorHex: profile.avatarColor,
                         photoURL: profile.photoURL)
            } trailing: {
                buttons
            }
        }
        .buttonStyle(.dsListRow)
        .accessibilityHint("Opens their profile")
        // The row's buttons again, for VoiceOver: a button's label reads as one element.
        .accessibilityActions {
            if let title = action.title {
                Button(title, action: act)
            }
            if showsDecline, action == .accept {
                Button("Decline", action: decline)
            }
        }
        .contextMenu {
            Button("Report") { handlers.report(profile) }
            Button("Block", role: .destructive) { handlers.block(profile) }
            if action == .open {
                Button("Remove friend", role: .destructive) { handlers.remove(profile) }
            }
        }
    }

    /// "● Live" in green, then the @username and the detail.
    private var subtitle: Text? {
        let line = FriendsLayout.rowDetail(profile, detail: detail)
        guard isLive else {
            return line.map { Text(verbatim: $0) }
        }
        let live = Text("● Live").fontWeight(.semibold).foregroundStyle(DSColor.success)
        guard let line else { return live }
        return Text("\(live) · \(line)")
    }

    @ViewBuilder
    private var buttons: some View {
        let action = self.action
        if let title = action.title {
            let busy = handlers.isBusy(profile)
            // Dimmed while busy, never `.disabled`: a disabled button lets its tap through to
            // the row around it, and a second tap on "Add" would open the profile.
            HStack(spacing: DSSpacing.xs) {
                Button(title, action: act)
                    .buttonStyle(.dsPill(action == .accept ? .primary : .neutral))
                    // "Pending" is quieter than the buttons that add someone, and still cancels.
                    .opacity(busy ? DSOpacity.disabled : action == .pending ? DSOpacity.pressed : 1)
                if showsDecline, action == .accept {
                    DSIconButton(systemName: "xmark", label: String(localized: "Decline"), size: .small, fill: .raised,
                                 action: decline)
                        .opacity(busy ? DSOpacity.disabled : 1)
                }
            }
        }
    }

    private func act() {
        guard !handlers.isBusy(profile) else { return }
        handlers.act(action, profile)
    }

    private func decline() {
        guard !handlers.isBusy(profile) else { return }
        handlers.decline(profile)
    }
}

/// A contact who is not on Tracksip, with the button that invites them.
struct ContactInviteRow: View {
    private let entry: ContactEntry
    private let isInvited: Bool
    private let canInvite: Bool
    private let onInvite: () -> Void

    /// - Parameter canInvite: False without a username: the invite text carries it.
    init(_ entry: ContactEntry, isInvited: Bool, canInvite: Bool, onInvite: @escaping () -> Void) {
        self.entry = entry
        self.isInvited = isInvited
        self.canInvite = canInvite
        self.onInvite = onInvite
    }

    var body: some View {
        DSListRow(entry.name, subtitle: Text("Not on Tracksip yet"), titleWeight: .semibold) {
            DSAvatar(name: entry.name, colorHex: "")
        } trailing: {
            Button(isInvited ? "Invited" : "Invite", action: onInvite)
                .buttonStyle(.dsPill)
                .disabled(isInvited || !canInvite)
        }
    }
}
