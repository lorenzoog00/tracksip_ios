import SwiftUI

/// A photo's comments, as a sheet: holds the photo's `NightThreadStore` while it is up, asks
/// it again every few seconds, and hands `CommentsSheetContent` what it shows, blocked people
/// left out.
struct NightThreadSheet: View {
    let key: NightKey
    let ownerName: String
    /// The comment to mark; nil marks nothing.
    let highlightCommentId: String?
    /// The photo opened from the feed, drawn above its comments; nil for comments alone.
    var opened: PhotoFeedItem?
    var earlier: [PhotoPost] = []

    @EnvironmentObject private var friends: FriendsStore
    @Environment(\.socialServices) private var services
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store: NightThreadStore
    @StateObject private var actions = FriendActionCoordinator()
    @State private var draft = ""
    @State private var picked: [String] = []
    @State private var reportTarget: ThreadComment?
    /// This sheet holds its store (`NightThreadStore.hold()`) while it is up.
    @State private var holdsStore = false

    init(key: NightKey, ownerName: String, highlightCommentId: String? = nil,
         opened: PhotoFeedItem? = nil, earlier: [PhotoPost] = []) {
        self.key = key
        self.ownerName = ownerName
        self.highlightCommentId = highlightCommentId
        self.opened = opened
        self.earlier = earlier
        let myUid = FirebaseManager.shared.currentUserId() ?? ""
        _store = ObservedObject(wrappedValue: NightThreadStore.store(for: key, myUid: myUid))
    }

    var body: some View {
        let rows = commentRows
        let marked = ActivityPhotoResolve.highlight(commentIds: rows.map(\.comment.id), wanted: highlightCommentId)
        TimelineView(.periodic(from: .now, by: 30)) { context in
            CommentsSheetContent(
                title: NightThreadCopy.title(isOwn: store.isOwnNight, ownerName: ownerName),
                now: context.date,
                unavailable: store.isUnavailable || !store.hasUser,
                load: store.load,
                rows: rows,
                counts: store.summary.counts,
                mine: store.myReaction,
                reactors: visibleReactors,
                emptyMessage: NightThreadCopy.empty(isOwn: store.isOwnNight, ownerName: ownerName),
                markedRowId: rows.first { $0.comment.id == marked }?.id,
                draft: $draft,
                picked: $picked,
                suggestions: suggestions,
                profile: profile(username:),
                actions: CommentActions(
                    react: { reaction in Task { await store.react(reaction) } },
                    send: send,
                    delete: { comment in
                        services.haptic(.warning)
                        Task { await store.delete(comment) }
                    },
                    report: { reportTarget = $0 },
                    pick: pick
                ),
                lead: lead(now: context.date)
            )
        }
        .preferredColorScheme(.dark)
        // Comments alone: low enough that the post stays in view; typing doesn't grow it, a
        // drag does. An opened photo takes the whole screen.
        .presentationDetents(opened == nil ? [.fraction(0.55), .large] : [.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(DSColor.background)
        .friendActionDialogs(actions)
        .confirmationDialog("Report @\(reportTarget.map(displayName) ?? "")?",
                            isPresented: Binding(get: { reportTarget != nil }, set: { if !$0 { reportTarget = nil } }),
                            titleVisibility: .visible, presenting: reportTarget) { comment in
            Button("Report", role: .destructive) {
                // The server keeps a copy of the text with the author's username; the
                // thanks then offers to block them.
                let author = profile(uid: comment.uid, username: displayName(comment))
                actions.reportComment(comment.id, by: author, on: key, store: friends)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("We'll review their username and this comment.")
        }
        // The app's notices are hosted under the sheet; show them on it too.
        .noticeHost()
        .onAppear {
            syncUsername()
            if !holdsStore {
                store.hold()
                holdsStore = true
            }
        }
        .onDisappear {
            if holdsStore {
                store.release()
                holdsStore = false
            }
        }
        .onChange(of: friends.myProfile?.username) { _, _ in syncUsername() }
        .task {
            await store.refresh()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { break }
                await store.refresh()
            }
        }
    }

    /// The opened photo above the comments, when there is one.
    private func lead(now: Date) -> AnyView? {
        guard let opened else { return nil }
        let store = self.store
        let lead = OpenedPhotoLead(item: opened, now: now, mine: store.myReaction, earlier: earlier,
                                   react: { reaction in Task { await store.react(reaction) } },
                                   close: { dismiss() })
        return AnyView(lead)
    }

    // MARK: - Data

    /// Comments minus anyone I blocked (the server filters too; this covers listener and
    /// pending data).
    private var visibleComments: [ThreadComment] {
        let blocked = friends.blockedUidSet
        return store.shownComments.filter { !blocked.contains($0.uid) }
    }

    private var commentRows: [CommentRowModel] {
        let visible = visibleComments
        return zip(CommentRowKeys.keys(visible, myUid: store.myUid), visible).map { id, comment in
            let name = displayName(comment)
            return CommentRowModel(
                id: id, comment: comment, name: name, author: profile(uid: comment.uid, username: name),
                isOwner: comment.uid == key.owner,
                canDelete: !comment.isPending && (comment.uid == store.myUid || store.isOwnNight),
                canReport: !comment.isPending && comment.uid != store.myUid)
        }
    }

    /// `reactedNames` holds names only, so blocks are matched by username.
    private var blockedNames: Set<String> { Set(friends.blocked.map { $0.username.lowercased() }) }

    private var visibleReactors: [String] {
        let blocked = blockedNames
        return store.reactedNames.filter { !blocked.contains($0.lowercased()) }
    }

    private var myName: String { friends.myProfile?.username ?? store.myUsername }

    private func displayName(_ comment: ThreadComment) -> String {
        if !comment.username.isEmpty { return comment.username }
        return comment.uid == store.myUid ? myName : ""
    }

    private func profile(uid: String, username: String) -> FriendProfile {
        if let me = friends.myProfile, me.uid == uid { return me }
        if let friend = friends.friends.first(where: { $0.uid == uid }) { return friend }
        return FriendProfile(uid: uid, username: username, photoURL: nil, avatarColor: "")
    }

    private func profile(username: String) -> FriendProfile {
        friends.friends.first { $0.username.caseInsensitiveCompare(username) == .orderedSame }
            ?? FriendProfile(uid: username, username: username, photoURL: nil, avatarColor: "")
    }

    private func suggestions(_ query: String) -> [MentionCandidate] {
        let blocked = blockedNames
        let commenters = visibleComments.reversed().filter { !$0.isPending }.map(\.username)
        return MentionSuggestions.candidates(
            query: query, owner: ownerName, reacted: visibleReactors,
            commenters: commenters.filter { !blocked.contains($0.lowercased()) },
            friends: friends.friends.map(\.username), me: myName)
    }

    // MARK: - Actions

    private func syncUsername() {
        if let me = friends.myProfile?.username, !me.isEmpty { store.myUsername = me }
    }

    /// Completed at the end of the text, where people type (the field has no cursor binding).
    private func pick(_ name: String) {
        guard let done = MentionSuggestions.complete(draft, cursor: draft.count, with: name) else { return }
        services.haptic(.selection)
        draft = done.text
        if !picked.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            picked.append(name)
        }
    }

    private func send() {
        let text = draft
        guard CommentDraft.canSend(text) else { return }
        let mentioned = picked
        services.haptic(.light)
        draft = ""
        picked = []
        Task {
            let sent = await store.send(text)
            // It failed (the store showed why): the text comes back to try again, unless
            // something new has been typed meanwhile.
            if !sent && draft.isEmpty {
                draft = text
                picked = mentioned
            }
        }
    }
}
