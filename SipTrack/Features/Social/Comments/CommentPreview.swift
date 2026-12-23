import SwiftUI

/// A post's newest comments as its card shows them, after BeReal and Instagram: up to two lines
/// of "@name words", newest last, under "View all N comments" when the photo has more.
nonisolated struct CommentPreview: Equatable {
    var lines: [ThreadComment] = []
    var viewAll: String?

    static let shown = 2

    /// `latest` is the summary's newest comments, kept live by its listener, and `sending` my
    /// comments on their way; each comment counts once. `count` is the photo's count without
    /// people I blocked, nil when the summary can't tell (no number then).
    static func make(latest: [ThreadComment], sending: [ThreadComment], blocked: Set<String>, count: Int?) -> CommentPreview {
        var ids: Set<String> = []
        // One already back in the summary (same words, sent about then) is the same comment.
        let landed = { (mine: ThreadComment) in
            latest.contains { $0.uid == mine.uid && $0.text == mine.text && abs($0.at.timeIntervalSince(mine.at)) < 120 }
        }
        let all = (latest + sending.filter { !landed($0) })
            .filter { !blocked.contains($0.uid) && ids.insert($0.id).inserted }
            .sorted { $0.at < $1.at }
        let lines = Array(all.suffix(shown))
        guard !lines.isEmpty else { return CommentPreview() }
        guard let count else { return CommentPreview(lines: lines, viewAll: String(localized: "View all comments")) }
        let total = max(count, all.count)
        return CommentPreview(lines: lines, viewAll: total > lines.count ? String(localized: "View all \(total) comments") : nil)
    }
}

/// My comment's way to the server, step by step on the thread's list, so the sheet and the card
/// show it at once and lose it if the server says no.
nonisolated enum CommentSend {
    static func pending(_ text: String, uid: String, username: String, at: Date) -> ThreadComment {
        ThreadComment(id: "pending-\(UUID().uuidString)", uid: uid, username: username, text: text,
                      mentions: [], at: at, isPending: true)
    }

    /// The server's copy takes the pending one's place, or only the pending one goes when a
    /// refresh already brought the copy in.
    static func confirm(_ sent: ThreadComment, pendingId: String, in comments: [ThreadComment]) -> [ThreadComment] {
        guard let index = comments.firstIndex(where: { $0.id == pendingId }) else { return comments }
        var result = comments
        if result.contains(where: { $0.id == sent.id }) { result.remove(at: index) } else { result[index] = sent }
        return result
    }

    static func rollBack(_ pendingId: String, in comments: [ThreadComment]) -> [ThreadComment] {
        comments.filter { $0.id != pendingId }
    }
}

/// Under a post: "View all N comments", then the newest lines; all of it opens the comments.
struct CommentPreviewLines: View {
    let preview: CommentPreview
    let open: () -> Void

    var body: some View {
        if !preview.lines.isEmpty {
            Button(action: open) {
                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    if let viewAll = preview.viewAll {
                        Text(viewAll).foregroundStyle(DSColor.textSecondary)
                    }
                    ForEach(preview.lines) { comment in
                        Text(CommentWords.attributed(comment, withName: true))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            // Sending, like its row in the sheet.
                            .opacity(comment.isPending ? 0.6 : 1)
                    }
                }
                .dsText(.footnote)
                .frame(maxWidth: .infinity, minHeight: DSSize.touchTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(DSPlainButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(([preview.viewAll].compactMap { $0 }
                                 + preview.lines.map { "@\($0.username): \($0.text)" }).joined(separator: ". "))
            .accessibilityHint("Opens the comments")
        }
    }
}
