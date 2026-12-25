import SwiftUI

/// One comment as the sheet lists it, with what I may do to it worked out by the host.
struct CommentRowModel: Identifiable {
    /// `CommentRowKeys`: my pending comment keeps its row when the server's copy replaces it.
    let id: String
    let comment: ThreadComment
    /// Its author's username, mine filled in for a comment of mine still sending.
    let name: String
    let author: FriendProfile
    /// Written by the photo's owner.
    var isOwner = false
    var canDelete = false
    var canReport = false
}

/// What the sheet does when something in it is used; the host does the work.
struct CommentActions {
    var react: (Reaction) -> Void = { _ in }
    /// The draft is sent; the host clears it and gives it back if the send fails.
    var send: () -> Void = {}
    var delete: (ThreadComment) -> Void = { _ in }
    /// Asks first ("Report @x?"), in the host.
    var report: (ThreadComment) -> Void = { _ in }
    /// A suggested name was picked: the host completes it in the draft.
    var pick: (String) -> Void = { _ in }
}

/// A photo's comments, as a sheet over the feed (BeReal, Instagram): a title; both reaction
/// pills and the faces of who reacted; the comments as plain rows (bold name, grey time, the
/// words); and a pill-shaped field with a round send button, above the keyboard. A photo that is
/// gone says so and nothing else.
struct CommentsSheetContent: View {
    let title: String
    let now: Date
    var unavailable = false
    var load: ThreadLoad = .loaded
    var rows: [CommentRowModel] = []
    var counts: [Reaction: Int] = [:]
    var mine: Reaction?
    /// Who reacted, blocked people left out; "you" is added for `mine`.
    var reactors: [String] = []
    /// Under "No comments yet" (`NightThreadCopy.empty`).
    var emptyMessage = ""
    /// The comment opened from the bell, by row id: brought into view once, then it pulses.
    var markedRowId: String?
    @Binding var draft: String
    /// Names picked from the suggestions; the ones still in the draft show as pills.
    @Binding var picked: [String]
    /// The names to suggest for the `@query` being typed.
    var suggestions: (String) -> [MentionCandidate] = { _ in [] }
    /// The avatar beside a suggested name.
    var profile: (String) -> FriendProfile = { FriendProfile(uid: $0, username: $0, photoURL: nil, avatarColor: "") }
    var actions = CommentActions()
    /// Opened from the comment button: the field takes the keyboard at once.
    var typing = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var composerFocused: Bool
    /// The list went to the marked comment, or someone scrolled it first: it never goes by itself again.
    @State private var scrolledToMark = false
    @State private var markPulse = 0

    private static var bottomID: String { "thread-bottom" }

    var body: some View {
        let shown = mentionSuggestions
        let pills = MentionSuggestions.stillMentioned(picked, in: draft)
        let hasCounter = CommentDraft.length(draft) >= CommentDraft.counterFrom
        VStack(spacing: 0) {
            if unavailable {
                DSEmptyState(systemImage: "moon.zzz", title: NightThreadCopy.unavailable)
                    .frame(maxHeight: .infinity)
            } else {
                Text(title)
                    .dsText(.headline, color: DSColor.textPrimary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, DSSpacing.l)
                reactions
                    .padding(.horizontal, DSSpacing.m)
                    .padding(.vertical, DSSpacing.s)
                Rectangle().fill(DSColor.separator).frame(height: DSSize.hairline)
                comments
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !unavailable { composer(suggesting: shown, mentioning: pills) }
        }
        .animation(DSMotion.fade, value: unavailable)
        // Out here, so the comments make room as the field's part of the sheet grows and shrinks.
        // The suggested names narrow with no animation, so they keep up with the typing.
        .animation(listAnimation, value: [shown.isEmpty, hasCounter])
        .animation(listAnimation, value: pills)
        // Sent, the field closes up; otherwise only colours change (the first letter, the limit).
        .animation(draft.isEmpty ? listAnimation : DSMotion.fade, value: CommentDraft.canSend(draft))
        .background(DSColor.background.ignoresSafeArea())
        .onAppear { if typing && !unavailable { composerFocused = true } }
    }

    // MARK: - Header

    /// 🍻 13 · 💧 2, then the faces of who reacted and "and 10 more".
    private var reactions: some View {
        let faces = Array(reactors.prefix(3))
        let total = max(counts.values.reduce(0, +), reactors.count + (mine == nil ? 0 : 1))
        let more = total - faces.count
        return HStack(spacing: DSSpacing.xs) {
            ReactionPills(counts: counts, mine: mine, onReact: actions.react)
            Spacer(minLength: DSSpacing.xs)
            HStack(spacing: DSSpacing.xs) {
                HStack(spacing: -DSSpacing.xs) {
                    ForEach(faces, id: \.self) { name in
                        let person = profile(name)
                        DSAvatar(name: person.username, colorHex: person.avatarColor, photoURL: person.photoURL)
                            .scaleEffect(DSSize.pill / DSSize.avatar)
                            .frame(width: DSSize.pill, height: DSSize.pill)
                            .overlay { Circle().strokeBorder(DSColor.background, lineWidth: DSSize.hairline) }
                    }
                }
                if more > 0 && !faces.isEmpty {
                    Text("and \(more) more")
                        .dsText(.footnote, color: DSColor.textSecondary)
                        .lineLimit(1)
                }
            }
            .animation(DSMotion.fade, value: faces)
            .animation(DSMotion.fade, value: more > 0)
            // Who reacted, by name, for VoiceOver; the faces are drawn only.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(NightThreadCopy.reacted(reactors, includingMe: mine != nil))
        }
    }

    // MARK: - Comments

    private var comments: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if rows.isEmpty { noRows.transition(.opacity) }
                    ForEach(rows) { row in
                        commentRow(row)
                            .id(row.id)
                            // Mine rises from the field as it is sent; any other only fades, in or out.
                            .transition(row.comment.isPending
                                        ? DSMotion.slide(from: .bottom, reduceMotion: reduceMotion) : .opacity)
                    }
                    Color.clear.frame(height: DSSize.hairline).id(Self.bottomID)
                }
                .padding(.horizontal, DSSpacing.m)
                .padding(.vertical, DSSpacing.xs)
                // The innermost wins: the thread arriving fades in, even as it brings rows.
                .animation(DSMotion.fade, value: load)
                .animation(listAnimation, value: rows.map(\.id))
                .animation(DSMotion.fade, value: rows.map(\.comment.isPending))
            }
            // The newest comments first in view, by the field.
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onScrollPhaseChange { _, phase in if phase == .interacting { scrolledToMark = true } }
            // My comment just went out: bring it into view, at the row's own pace.
            .onChange(of: rows.last?.id) { _, _ in
                guard rows.last?.comment.isPending == true else { return }
                withAnimation(reduceMotion ? nil : listAnimation) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
            }
            // The marked comment, once the whole thread is here: to the middle once, then a pulse.
            .task(id: load == .loaded ? markedRowId : nil) {
                guard load == .loaded, let markedRowId, !scrolledToMark else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                scrolledToMark = true
                proxy.scrollTo(markedRowId, anchor: .center)
                if !reduceMotion { markPulse += 1 }
            }
        }
    }

    @ViewBuilder
    private var noRows: some View {
        switch load {
        case .loaded:
            DSEmptyState(systemImage: "bubble.left.and.bubble.right", title: String(localized: "No comments yet"), message: emptyMessage)
        case .loading:
            ProgressView()
                .tint(DSColor.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, DSSpacing.xl)
                .accessibilityLabel("Loading comments")
        case .failed:
            // The host keeps asking every few seconds.
            DSEmptyState(title: String(localized: "Couldn't load the comments"), message: String(localized: "Trying again…"))
        }
    }

    private func commentRow(_ row: CommentRowModel) -> some View {
        let comment = row.comment
        let marked = row.id == markedRowId
        let when = comment.isPending ? String(localized: "Sending…") : FriendNightFormat.ago(now.timeIntervalSince(comment.at))
        return HStack(alignment: .top, spacing: DSSpacing.s) {
            DSAvatar(name: row.author.username.isEmpty ? row.name : row.author.username,
                     colorHex: row.author.avatarColor, photoURL: row.author.photoURL)
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                HStack(spacing: DSSpacing.xs) {
                    Text(verbatim: "@\(row.name)")
                        .dsText(.footnote, weight: .semibold, color: DSColor.textPrimary)
                        .lineLimit(1)
                    if row.isOwner {
                        Text("Owner")
                            .dsText(.caption, color: DSColor.textSecondary)
                            .padding(.horizontal, DSSpacing.xs)
                            .background(DSColor.surfaceRaised, in: Capsule())
                    }
                    Text(when)
                        .dsText(.footnote, color: DSColor.textTertiary)
                        .lineLimit(1)
                        .fixedSize()
                        .contentTransition(.opacity)
                }
                Text(CommentWords.attributed(comment, withName: false))
                    .dsText(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, DSSpacing.s)
        .padding(.horizontal, marked ? DSSpacing.s : .zero)
        .frame(maxWidth: .infinity, minHeight: DSSize.touchTarget, alignment: .leading)
        .background {
            if marked {
                RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                    .fill(DSColor.surface)
            }
        }
        .keyframeAnimator(initialValue: 1.0, trigger: marked ? markPulse : 0) { content, scale in
            content.scaleEffect(scale)
        } keyframes: { _ in
            KeyframeTrack {
                // After the sheet coming up has settled, so it's seen.
                LinearKeyframe(1, duration: 0.45)
                CubicKeyframe(1.03, duration: 0.3)
                CubicKeyframe(1, duration: 0.3)
            }
        }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        .contentShape(Rectangle())
        // Sent at 60 %, solid once the server has it.
        .opacity(comment.isPending ? 0.6 : 1)
        .contextMenu {
            if row.canDelete {
                Button(role: .destructive) { actions.delete(comment) } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
            if row.canReport {
                Button { actions.report(comment) } label: {
                    Label("Report", systemImage: "flag")
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("@\(row.name), \(comment.isPending ? String(localized: "sending") : when): \(comment.text)")
        .accessibilityHint(row.canDelete || row.canReport ? "Long press for options" : "")
        .accessibilityAction(named: "Delete") { if row.canDelete { actions.delete(comment) } }
        .accessibilityAction(named: "Report") { if row.canReport { actions.report(comment) } }
    }

    // MARK: - Composer

    /// Mentions are completed at the end of the text: the field has no `selection:` binding,
    /// which crashed the app on iOS 18 as soon as it was tapped.
    private var mentionSuggestions: [MentionCandidate] {
        guard composerFocused, let query = MentionText.activeQuery(in: draft, cursor: draft.count) else { return [] }
        return suggestions(query)
    }

    private func composer(suggesting shown: [MentionCandidate], mentioning pills: [String]) -> some View {
        let length = CommentDraft.length(draft)
        let canSend = CommentDraft.canSend(draft)
        let over = length > CommentDraft.maxLength
        return VStack(spacing: DSSpacing.xs) {
            if !shown.isEmpty {
                suggestionList(shown).transition(.opacity)
            }
            if !pills.isEmpty {
                pillRow(pills).transition(.opacity)
            }
            HStack(alignment: .bottom, spacing: DSSpacing.xs) {
                TextField("Comment on the photo", text: $draft,
                          prompt: Text("Comment on the photo…").foregroundStyle(DSColor.textTertiary),
                          axis: .vertical)
                    .lineLimit(1...5)
                    .dsText(.body, color: DSColor.textPrimary)
                    .tint(DSColor.textPrimary)
                    .focused($composerFocused)
                    .padding(.horizontal, DSSpacing.m)
                    .padding(.vertical, DSSpacing.s)
                    .frame(minHeight: DSSize.touchTarget)
                    .background(DSColor.surfaceRaised, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(over ? DSColor.danger : DSColor.separator, lineWidth: DSSize.hairline)
                    }
                    .accessibilityLabel("Comment")
                Button(action: actions.send) {
                    Image(systemName: "arrow.up")
                        .dsText(.body, weight: .bold, color: canSend ? DSColor.onPrimary : DSColor.textTertiary)
                        .frame(width: DSSize.iconButton, height: DSSize.iconButton)
                        .background(canSend ? DSColor.primaryFill : DSColor.surfaceRaised, in: Circle())
                        .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DSPlainButtonStyle())
                .disabled(!canSend)
                .accessibilityLabel("Send")
            }
            if length >= CommentDraft.counterFrom {
                Text("\(length)/\(CommentDraft.maxLength)")
                    .dsText(.footnote, weight: .semibold, color: over ? DSColor.danger : DSColor.textSecondary)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, DSSize.touchTarget + DSSpacing.xs)
                    .accessibilityLabel(over ? "\(length - CommentDraft.maxLength) characters over the limit"
                                             : "\(CommentDraft.maxLength - length) characters left")
            }
        }
        .padding(.horizontal, DSSpacing.s)
        .padding(.vertical, DSSpacing.xs)
        .background {
            DSColor.background
                .overlay(alignment: .top) { Rectangle().fill(DSColor.separator).frame(height: DSSize.hairline) }
                .ignoresSafeArea()
        }
    }

    private func suggestionList(_ list: [MentionCandidate]) -> some View {
        VStack(spacing: 0) {
            ForEach(list) { candidate in
                Button { actions.pick(candidate.username) } label: {
                    HStack(spacing: DSSpacing.s) {
                        let person = profile(candidate.username)
                        DSAvatar(name: person.username, colorHex: person.avatarColor, photoURL: person.photoURL)
                        Text(verbatim: "@\(candidate.username)")
                            .dsText(.body, weight: .semibold, color: DSColor.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: DSSpacing.xs)
                        Text(candidate.source.label)
                            .dsText(.footnote, color: DSColor.textTertiary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, DSSpacing.s)
                    .frame(maxWidth: .infinity, minHeight: DSSize.row, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DSPlainButtonStyle())
                .accessibilityLabel("Mention @\(candidate.username)")
            }
        }
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
    }

    /// The names picked so far, as pills.
    private func pillRow(_ pills: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DSSpacing.xs) {
                Text("Mentioning")
                    .dsText(.footnote, color: DSColor.textTertiary)
                ForEach(pills, id: \.self) { name in
                    Text(verbatim: "@\(name)")
                        .dsText(.footnote, weight: .semibold, color: DSColor.textPrimary)
                        .padding(.horizontal, DSSpacing.xs)
                        .padding(.vertical, DSSpacing.xxs)
                        .background(DSColor.surfaceRaised, in: Capsule())
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var listAnimation: Animation {
        reduceMotion ? DSMotion.fade : DSMotion.settle
    }
}
