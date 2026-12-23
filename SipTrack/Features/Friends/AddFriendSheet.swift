import SwiftUI

/// What looking up a shared profile link found.
nonisolated enum AddFriendLookup: Equatable {
    case loading
    case notFound
    case failed
    case found(FriendProfile)
}

/// Where I stand with the person a link opened, which decides the sheet's button.
nonisolated enum AddFriendRelation: Equatable {
    /// My own link.
    case me
    case friend
    /// I asked: "Request sent".
    case outgoing
    /// They asked: "Accept".
    case incoming
    /// Nobody has asked: "Add friend".
    case stranger

    /// - Parameter rowState: Changed on the tap, before the server answers.
    static func of(uid: String, myUid: String?, rowState: PendingFriendActions.RowState) -> AddFriendRelation {
        if uid == myUid { return .me }
        switch rowState {
        case .friend: return .friend
        case .accept: return .incoming
        case .pending: return .outgoing
        case .add: return .stranger
        }
    }

    /// Report and Block are offered to anyone but me and my friends.
    var offersReport: Bool {
        self != .me && self != .friend
    }
}

/// Opened from a shared profile link (`/u/<username>` or the QR code): finds the person
/// and offers the one thing to do, Add friend or Accept.
struct AddFriendSheet: View {
    let username: String

    @EnvironmentObject private var friends: FriendsStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var coordinator = FriendActionCoordinator()
    @State private var lookup: AddFriendLookup = .loading
    @State private var errorText: String?

    private var relation: AddFriendRelation? {
        guard case .found(let profile) = lookup else { return nil }
        return .of(uid: profile.uid, myUid: friends.myProfile?.uid, rowState: friends.rowState(for: profile.uid))
    }

    var body: some View {
        ScrollView {
            AddFriendContent(
                lookup: lookup,
                relation: relation,
                errorText: errorText,
                isBusy: isBusy,
                onClose: { dismiss() },
                onRetry: { Task { await resolve() } },
                onAdd: { add() },
                onAccept: { accept() },
                onReport: { profile in coordinator.reportTarget = profile },
                onBlock: { profile in coordinator.blockTarget = profile }
            )
        }
        .background(DSColor.background)
        .preferredColorScheme(.dark)
        // A notice would show under the sheet: the error goes under the button instead.
        .friendActionDialogs(coordinator) { errorText = String(localized: "\($0.title): \($0.message)") }
        .task(id: username) { await resolve() }
        .onChange(of: friends.blocked.map(\.uid)) { _, ids in
            if case .found(let profile) = lookup, ids.contains(profile.uid) { dismiss() }
        }
    }

    /// An action on them is out, or the store has not heard back yet: no second tap.
    private var isBusy: Bool {
        guard case .found(let profile) = lookup else { return false }
        return coordinator.isBusy(profile) || friends.pending.isPending(profile.uid)
    }

    // The store flips the button at once; a failure flips it back and shows under it.

    private func add() {
        guard case .found(let profile) = lookup else { return }
        errorText = nil
        coordinator.run(profile, failure: String(localized: "Couldn't send request")) {
            try await friends.sendRequest(to: profile.uid)
        }
    }

    private func accept() {
        guard case .found(let profile) = lookup else { return }
        errorText = nil
        coordinator.run(profile, failure: String(localized: "Couldn't accept request")) {
            try await friends.respond(to: profile.uid, accept: true)
        }
    }

    private func resolve() async {
        lookup = .loading
        errorText = nil
        // Search may not return the caller, so answer for myself here.
        if let me = friends.myProfile, me.username.lowercased() == username {
            lookup = .found(me)
            return
        }
        do {
            let found = try await friends.search(username)
            if Task.isCancelled { return }
            if let match = found.first(where: { $0.username.lowercased() == username }) {
                lookup = .found(match)
            } else {
                lookup = .notFound
            }
        } catch {
            if Task.isCancelled { return }
            lookup = .failed
            errorText = error.localizedDescription
        }
    }
}

/// What the add-friend sheet draws, from values: its bar, then the person and the button,
/// or why there is no one to show.
struct AddFriendContent: View {
    private let lookup: AddFriendLookup
    private let relation: AddFriendRelation?
    private let errorText: String?
    private let isBusy: Bool
    private let onClose: () -> Void
    private let onRetry: () -> Void
    private let onAdd: () -> Void
    private let onAccept: () -> Void
    private let onReport: (FriendProfile) -> Void
    private let onBlock: (FriendProfile) -> Void

    /// - Parameters:
    ///   - relation: Where I stand with the person found; nil until someone is.
    ///   - errorText: Why the last action or lookup failed, under the button.
    init(lookup: AddFriendLookup, relation: AddFriendRelation?, errorText: String?, isBusy: Bool,
         onClose: @escaping () -> Void, onRetry: @escaping () -> Void,
         onAdd: @escaping () -> Void, onAccept: @escaping () -> Void,
         onReport: @escaping (FriendProfile) -> Void, onBlock: @escaping (FriendProfile) -> Void) {
        self.lookup = lookup
        self.relation = relation
        self.errorText = errorText
        self.isBusy = isBusy
        self.onClose = onClose
        self.onRetry = onRetry
        self.onAdd = onAdd
        self.onAccept = onAccept
        self.onReport = onReport
        self.onBlock = onBlock
    }

    var body: some View {
        VStack(spacing: DSSpacing.l) {
            bar
            content
            if let errorText {
                Text(errorText)
                    .dsText(.footnote, color: DSColor.danger)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(DSSpacing.m)
    }

    private var bar: some View {
        HStack(spacing: DSSpacing.xs) {
            DSIconButton(systemName: "xmark", label: String(localized: "Close"), action: onClose)
            Text("Add friend")
                .dsText(.headline, color: DSColor.textPrimary)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            if case .found(let profile) = lookup, relation?.offersReport == true {
                moreMenu(profile)
            } else {
                Color.clear
                    .frame(width: DSSize.iconButton, height: DSSize.iconButton)
            }
        }
    }

    /// Report and Block, in a circle like the close button's.
    private func moreMenu(_ profile: FriendProfile) -> some View {
        Menu {
            Button("Report") { onReport(profile) }
            Button("Block", role: .destructive) { onBlock(profile) }
        } label: {
            Image(systemName: "ellipsis")
                .dsText(.body, weight: .semibold)
                .dynamicTypeSize(.large)
                .foregroundStyle(DSColor.textPrimary)
                .frame(width: DSSize.iconButton, height: DSSize.iconButton)
                .background(DSColor.surface, in: Circle())
                .dsTouchTarget(width: DSSize.iconButton, height: DSSize.iconButton)
        }
        .disabled(isBusy)
        .accessibilityLabel("More options")
    }

    @ViewBuilder
    private var content: some View {
        switch lookup {
        case .loading:
            ProgressView()
                .tint(DSColor.textSecondary)
                .frame(maxWidth: .infinity, minHeight: DSSize.row * 2)
        case .notFound:
            DSEmptyState(systemImage: "person.crop.circle.badge.questionmark",
                         title: String(localized: "No one with that username"))
        case .failed:
            DSEmptyState(systemImage: "wifi.exclamationmark", title: String(localized: "Couldn't look that up"),
                         message: String(localized: "Check your connection and try again.")) {
                Button("Try again", action: onRetry)
                    .buttonStyle(.dsSecondary)
            }
        case .found(let profile):
            VStack(spacing: DSSpacing.l) {
                ProfileHeader(profile)
                if let relation {
                    action(for: relation)
                }
            }
        }
    }

    @ViewBuilder
    private func action(for relation: AddFriendRelation) -> some View {
        switch relation {
        case .me:
            note(String(localized: "That's your own profile"))
        case .friend:
            note(String(localized: "You're already friends"))
        case .outgoing:
            note(String(localized: "Request sent"))
        case .incoming:
            Button("Accept", action: onAccept)
                .buttonStyle(.dsPrimary)
                .disabled(isBusy)
        case .stranger:
            Button("Add friend", action: onAdd)
                .buttonStyle(.dsPrimary)
                .disabled(isBusy)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .dsText(.body, color: DSColor.textSecondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}
