import Foundation

/// What a person's row offers, from where I stand with them. The one place that decides it,
/// for every list of the Friends screen.
nonisolated enum FriendRowAction: Equatable {
    /// Nobody has asked: send a request.
    case add
    /// I asked: the button takes the request back, once confirmed.
    case pending
    /// They asked: accept.
    case accept
    /// Already friends: the row only opens the profile.
    case open

    init(_ state: PendingFriendActions.RowState) {
        switch state {
        case .add: self = .add
        case .pending: self = .pending
        case .accept: self = .accept
        case .friend: self = .open
        }
    }

    /// The button's label; nil when the row has no button.
    var title: String? {
        switch self {
        case .add: String(localized: "Add")
        case .pending: String(localized: "Pending")
        case .accept: String(localized: "Accept")
        case .open: nil
        }
    }

    /// The title of the notice when the action fails.
    var failureTitle: String {
        switch self {
        case .add, .accept, .open: String(localized: "Couldn't update request")
        case .pending: String(localized: "Couldn't cancel request")
        }
    }
}

/// The friend actions a row can take. `FriendsStore` is the one that takes them: it also
/// flips the row at once, which the profile, the add-friend sheet and the bell read too.
@MainActor
protocol FriendActing: AnyObject {
    func rowState(for uid: String) -> PendingFriendActions.RowState
    func sendRequest(to uid: String) async throws
    func respond(to uid: String, accept: Bool) async throws
    func cancelRequest(to uid: String) async throws
    func unblock(_ uid: String) async throws
}

extension FriendsStore: FriendActing {}

extension FriendRowAction {
    /// Felt on the tap, as the button flips. Accepting is the one that finishes something:
    /// we are friends.
    @MainActor
    var haptic: HapticPattern { self == .accept ? .success : .light }

    /// `.add` sends a request, `.accept` accepts, `.pending` cancels (the caller confirms
    /// first), `.open` does nothing.
    @MainActor
    func perform(on uid: String, with friends: any FriendActing) async throws {
        switch self {
        case .add:
            try await friends.sendRequest(to: uid)
        case .accept:
            try await friends.respond(to: uid, accept: true)
        case .pending:
            try await friends.cancelRequest(to: uid)
        case .open:
            break
        }
    }
}
