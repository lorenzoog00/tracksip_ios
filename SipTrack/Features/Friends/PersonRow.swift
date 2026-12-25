import SwiftUI

/// The one row for a person, in every list of the Friends screens: avatar, name, a second
/// line, and the button `FriendRowAction` gives for where I stand with them. Touching the
/// row opens their profile; holding it offers Report and Block, and Remove friend for a
/// friend.
struct PersonRow: View {
    let profile: FriendProfile
    /// What goes after the @username on the second line: "In your contacts".
    var detail: String? = nil
    /// The person has a night running now.
    var isLive = false
    /// Why the person is suggested, for the profile the row opens.
    var reason: PersonSuggestion.Reason? = nil
    /// A request sent to me: an X beside "Accept".
    var showsDecline = false
    let handlers: FriendsRowHandlers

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
            // On the whole row: the chevron comes in as the last button goes.
            .animation(DSMotion.fade, value: action)
            .animation(DSMotion.fade, value: handlers.isBusy(profile))
            // Its place in the list moves with the list, never with the fades above.
            .geometryGroup()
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
                    .contentTransition(.opacity)
                    // "Pending" is quieter than the buttons that add someone, and still cancels.
                    // It looks the same while the request is on its way: "Add" dims once.
                    .opacity(action == .pending ? DSOpacity.pressed : busy ? DSOpacity.disabled : 1)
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
    let entry: ContactEntry
    let isInvited: Bool
    /// False without a username: the invite text carries it.
    let canInvite: Bool
    let onInvite: () -> Void

    var body: some View {
        DSListRow(entry.name, subtitle: Text("Not on Tracksip yet"), titleWeight: .semibold) {
            DSAvatar(name: entry.name, colorHex: "")
        } trailing: {
            Button(isInvited ? "Invited" : "Invite", action: onInvite)
                .buttonStyle(.dsPill)
                .disabled(isInvited || !canInvite)
                .contentTransition(.opacity)
                .animation(DSMotion.fade, value: isInvited)
        }
    }
}
