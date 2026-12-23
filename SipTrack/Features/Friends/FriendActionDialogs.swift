import SwiftUI
import Combine

/// What went wrong with a remove, block or report: what failed and why.
struct FriendActionFailure: Equatable, Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// State and helpers shared by every screen that can remove, block or report someone.
@MainActor
final class FriendActionCoordinator: ObservableObject {
    @Published var removeTarget: FriendProfile?
    @Published var blockTarget: FriendProfile?
    @Published var reportTarget: FriendProfile?
    @Published var thanksTarget: FriendProfile?
    @Published private(set) var busy: Set<String> = []
    /// The last action that failed, until `friendActionDialogs` has shown it.
    @Published var failure: FriendActionFailure?

    func isBusy(_ profile: FriendProfile) -> Bool { busy.contains(profile.uid) }

    /// Runs `action` on `profile` unless one is still out for `key` (their uid by default);
    /// `failure` titles the notice if it throws.
    func run(_ profile: FriendProfile, key: String? = nil, failure title: String,
             _ action: @escaping () async throws -> Void, then succeeded: @escaping () -> Void = {}) {
        let busyKey = key ?? profile.uid
        guard !busy.contains(busyKey) else { return }
        busy.insert(busyKey)
        Task {
            do {
                try await action()
                succeeded()
            } catch {
                failure = FriendActionFailure(title: title, message: error.localizedDescription)
            }
            busy.remove(busyKey)
        }
    }

    func report(_ profile: FriendProfile, _ kind: ReportKind, store: FriendsStore) {
        submitReport(profile) { try await store.report(profile.uid, kind: kind) }
    }

    /// Reports one comment `profile` wrote on the night `key`; then, like any report,
    /// thanks and offers to block them.
    func reportComment(_ commentId: String, by profile: FriendProfile, on key: NightKey, store: FriendsStore) {
        submitReport(profile) { try await store.reportComment(commentId, by: profile.uid, on: key) }
    }

    /// Reports one photo `profile` posted (the feed has already hidden it); then, like any
    /// report, thanks and offers to block them. Keyed by the photo, so reporting a second
    /// photo of theirs while the first report is still out sends it too.
    func reportPost(_ post: PhotoPost, by profile: FriendProfile, store: FriendsStore) {
        submitReport(profile, key: Self.reportKey(uid: profile.uid, postId: post.id)) {
            try await store.reportPost(post)
        }
    }

    /// What a report is kept from going twice by: the person, or for a photo the person
    /// and the photo.
    static func reportKey(uid: String, postId: String? = nil) -> String {
        guard let postId else { return uid }
        return "\(uid)#post:\(postId)"
    }

    /// Sends a report unless one with the same key (the person's uid by default) is still
    /// out; then thanks and offers to block `profile`.
    func submitReport(_ profile: FriendProfile, key: String? = nil, _ send: @escaping () async throws -> Void) {
        run(profile, key: key, failure: String(localized: "Couldn't send report"), send) { self.thanksTarget = profile }
    }
}

private struct FriendActionDialogs: ViewModifier {
    @EnvironmentObject var friends: FriendsStore
    @ObservedObject var coordinator: FriendActionCoordinator
    /// Shows a failure in place of the notice; nil shows the notice.
    let onFailure: ((FriendActionFailure) -> Void)?
    @Environment(\.showNotice) private var showNotice

    private func flag(_ keyPath: ReferenceWritableKeyPath<FriendActionCoordinator, FriendProfile?>) -> Binding<Bool> {
        Binding(
            get: { coordinator[keyPath: keyPath] != nil },
            set: { if !$0 { coordinator[keyPath: keyPath] = nil } }
        )
    }

    func body(content: Content) -> some View {
        content
            .alert(
                "Remove @\(coordinator.removeTarget?.username ?? "")?",
                isPresented: flag(\.removeTarget),
                presenting: coordinator.removeTarget
            ) { profile in
                Button("Remove", role: .destructive) {
                    coordinator.run(profile, failure: String(localized: "Couldn't remove friend")) { try await friends.remove(profile.uid) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert(
                "Block @\(coordinator.blockTarget?.username ?? "")?",
                isPresented: flag(\.blockTarget),
                presenting: coordinator.blockTarget
            ) { profile in
                Button("Block", role: .destructive) {
                    coordinator.run(profile, failure: String(localized: "Couldn't block")) { try await friends.block(profile.uid) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { profile in
                Text("@\(profile.username) won't be able to find you or send you requests. They'll also be removed from your friends.")
            }
            .confirmationDialog(
                "Report @\(coordinator.reportTarget?.username ?? "")",
                isPresented: flag(\.reportTarget),
                titleVisibility: .visible,
                presenting: coordinator.reportTarget
            ) { profile in
                Button("Username") { coordinator.report(profile, .username, store: friends) }
                Button("Photo") { coordinator.report(profile, .photo, store: friends) }
                Button("Cancel", role: .cancel) {}
            }
            .alert(
                "Thanks — we'll review it.",
                isPresented: flag(\.thanksTarget),
                presenting: coordinator.thanksTarget
            ) { profile in
                Button("Block @\(profile.username)", role: .destructive) {
                    coordinator.run(profile, failure: String(localized: "Couldn't block")) { try await friends.block(profile.uid) }
                }
                Button("Done", role: .cancel) {}
            }
            .onChange(of: coordinator.failure) { _, failure in
                guard let failure else { return }
                coordinator.failure = nil
                if let onFailure {
                    onFailure(failure)
                } else {
                    showNotice(.failure(failure.title, message: failure.message))
                }
            }
    }
}

extension View {
    /// Remove / Block / Report confirmations, driven by the coordinator, and a notice when one
    /// fails. A sheet passes `onFailure`, since a notice would draw beneath it.
    func friendActionDialogs(_ coordinator: FriendActionCoordinator,
                             onFailure: ((FriendActionFailure) -> Void)? = nil) -> some View {
        modifier(FriendActionDialogs(coordinator: coordinator, onFailure: onFailure))
    }
}
