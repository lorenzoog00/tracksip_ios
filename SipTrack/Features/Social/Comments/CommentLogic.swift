import SwiftUI

// The decisions behind a photo's comments, apart from the sheet so they are tested.

/// Someone who can be suggested after an `@`, and why they are on the list.
nonisolated struct MentionCandidate: Equatable, Identifiable {
    nonisolated enum Source: Equatable {
        case owner, reacted, commented, friend

        var label: String {
            switch self {
            case .owner: String(localized: "Owner")
            case .reacted: String(localized: "Reacted")
            case .commented: String(localized: "Commented")
            case .friend: String(localized: "Friend")
            }
        }
    }

    let username: String
    let source: Source

    var id: String { username.lowercased() }

    init(username: String, source: Source) {
        self.username = username
        self.source = source
    }
}

nonisolated enum MentionSuggestions {
    static let defaultLimit = 5

    /// Names starting with `query` (case-insensitive): the owner, then people who reacted,
    /// then commenters, then friends. Each name once, in its first group; never `me`. The
    /// server decides who can really be mentioned.
    static func candidates(query: String, owner: String, reacted: [String], commenters: [String],
                           friends: [String], me: String, limit: Int = MentionSuggestions.defaultLimit) -> [MentionCandidate] {
        let prefix = query.lowercased()
        let mine = me.lowercased()
        let groups: [([String], MentionCandidate.Source)] = [
            ([owner], .owner), (reacted, .reacted), (commenters, .commented), (friends, .friend)
        ]
        var seen: Set<String> = []
        var result: [MentionCandidate] = []
        for (names, source) in groups {
            for name in names {
                let key = name.lowercased()
                guard !key.isEmpty, key != mine, key.hasPrefix(prefix), !seen.contains(key) else { continue }
                seen.insert(key)
                result.append(MentionCandidate(username: name, source: source))
                if result.count >= limit { return result }
            }
        }
        return result
    }

    /// Replaces the `@partial` the cursor is in (and the rest of that name, if the cursor sits
    /// inside it) with `@name `. The new cursor lands after the space. nil when the cursor is
    /// not in a mention.
    static func complete(_ text: String, cursor: Int, with name: String) -> (text: String, cursor: Int)? {
        let chars = Array(text)
        let caret = min(max(0, cursor), chars.count)
        guard MentionText.activeQuery(in: text, cursor: caret) != nil else { return nil }
        var start = caret - 1
        while start >= 0, chars[start] != "@" { start -= 1 }
        guard start >= 0 else { return nil }
        var end = caret
        while end < chars.count, MentionText.isNameCharacter(chars[end]) { end += 1 }
        let spaceFollows = end < chars.count && chars[end] == " "
        let inserted = Array("@" + name + (spaceFollows ? "" : " "))
        let result = Array(chars[..<start]) + inserted + Array(chars[end...])
        return (String(result), start + inserted.count + (spaceFollows ? 1 : 0))
    }

    /// The picked names still written as `@name` in `text`, in `picked` order.
    static func stillMentioned(_ picked: [String], in text: String) -> [String] {
        let mentions = picked.map { ThreadMention(uid: "", username: $0) }
        let written = Set(MentionText.segments(text, mentions: mentions)
            .filter { $0.1 }
            .map { String($0.0.dropFirst()).lowercased() })
        return picked.filter { written.contains($0.lowercased()) }
    }
}

nonisolated enum CommentDraft {
    static let maxLength = 200
    /// The counter shows from here on.
    static let counterFrom = 180

    /// What the server counts: trimmed, one per Unicode scalar (JS `Array.from`).
    static func length(_ text: String) -> Int {
        text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
    }

    static func canSend(_ text: String) -> Bool {
        let count = length(text)
        return count > 0 && count <= maxLength
    }
}

nonisolated enum CommentRowKeys {
    /// Stable row identities. My comments are keyed by text and occurrence, so a pending
    /// comment keeps its row when the server's copy (new id) replaces it.
    static func keys(_ comments: [ThreadComment], myUid: String) -> [String] {
        var seen: [String: Int] = [:]
        return comments.map { comment in
            guard comment.uid == myUid else { return comment.id }
            let n = seen[comment.text, default: 0]
            seen[comment.text] = n + 1
            return "mine|\(n)|\(comment.text)"
        }
    }
}

/// The sheet's words.
nonisolated enum NightThreadCopy {
    /// "Your photo" / "@beto's photo"; "Comments" when a push opened it before the owner's
    /// name loaded.
    static func title(isOwn: Bool, ownerName: String) -> String {
        if isOwn { return String(localized: "Your photo") }
        return ownerName.isEmpty ? String(localized: "Comments") : String(localized: "@\(ownerName)'s photo")
    }

    static let unavailable = String(localized: "This photo is no longer available")

    /// Under "No comments yet".
    static func empty(isOwn: Bool, ownerName: String) -> String {
        if isOwn { return String(localized: "Your friends' comments show up here.") }
        return ownerName.isEmpty ? String(localized: "Say something.") : String(localized: "Say something to @\(ownerName).")
    }

    /// "Reacted: @beto, @lu, you", or "No reactions yet".
    static func reacted(_ names: [String], includingMe: Bool) -> String {
        let all = names.map { "@\($0)" } + (includingMe ? [String(localized: "you")] : [])
        return all.isEmpty ? String(localized: "No reactions yet") : String(localized: "Reacted: \(all.joined(separator: ", "))")
    }
}

/// A comment as it is written in a row: "@beto " in the name's weight when asked, then the
/// words, mentioned names standing out. Colours only: the row sets the font.
enum CommentWords {
    static func attributed(_ comment: ThreadComment, withName: Bool) -> AttributedString {
        var result = AttributedString()
        if withName {
            var name = AttributedString("@\(comment.username) ")
            name.foregroundColor = DSColor.textPrimary
            name.inlinePresentationIntent = .stronglyEmphasized
            result += name
        }
        for (text, isMention) in MentionText.segments(comment.text, mentions: comment.mentions) {
            var part = AttributedString(text)
            part.foregroundColor = isMention ? DSColor.textPrimary : (withName ? DSColor.textSecondary : DSColor.textPrimary)
            if isMention { part.inlinePresentationIntent = .stronglyEmphasized }
            result += part
        }
        return result
    }
}
