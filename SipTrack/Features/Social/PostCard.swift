import SwiftUI

/// A post's reactions and comments as they stand.
struct PostSocial: Equatable {
    var counts: [Reaction: Int] = [:]
    var mine: Reaction? = nil
    /// nil when some may be from people I blocked: no number then (the sheet has it).
    var commentCount: Int? = 0
    /// The newest comment from someone I haven't blocked.
    var latestComment: ThreadComment? = nil
}

/// What a post's card asks of the screen it is on.
struct PostActions {
    var openThread: () -> Void = {}
    /// The poster's night, from "Live".
    var openNight: () -> Void = {}
    /// nil on my own posts: there is no profile of mine to open from here.
    var openProfile: (() -> Void)? = nil
    /// Mine: "Delete photo", which the screen confirms.
    var delete: () -> Void = {}
    /// A friend's: "Report photo" and "Block @user".
    var report: () -> Void = {}
    var block: () -> Void = {}
    /// The same reaction again takes it back.
    var react: (Reaction) -> Void = { _ in }
    /// The photo is pinched (true) or let go (false).
    var zoom: (Bool) -> Void = { _ in }
}

/// One photo on the feed, after BeReal: who posted it and how long ago, a green "Live" while
/// their night is on (tap it for the night), the photos, the reactions and comments under
/// them, and the newest comment. ⋯ holds Delete on mine, Report and Block on a friend's.
struct PostCard: View {
    let item: PhotoFeedItem
    let now: Date
    let social: PostSocial
    let actions: PostActions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.socialServices) private var services
    /// The last double tap: pulses its pill and pops 🍻 on the photo.
    @State private var bump: ReactionBump?

    var body: some View {
        let live = item.night.isLive(now: now)
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            header(live: live)
            PostPhoto(post: item.post, accessibilityText: photoText(live: live), pop: bump?.id ?? 0,
                      onDoubleTap: doubleTap, onZoom: actions.zoom)
                // A pinched photo grows over the header and the reactions.
                .zIndex(1)
            footer
            if let comment = social.latestComment {
                latest(comment)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: social.latestComment?.id)
    }

    // MARK: - Header

    private func header(live: Bool) -> some View {
        HStack(spacing: DSSpacing.s) {
            who
            Spacer(minLength: 0)
            if live {
                Button(action: actions.openNight) {
                    HStack(spacing: DSSpacing.xxs) {
                        LiveDot()
                        Text("Live")
                            .foregroundStyle(DSColor.success)
                    }
                }
                .buttonStyle(.dsPill)
                .fixedSize()
                .accessibilityLabel(PostStatusLabel.spokenText(takenAt: item.post.takenAt, nightIsLive: true, now: now))
                .accessibilityHint("Opens the night")
            }
            menu
        }
    }

    /// The avatar, the name and how long ago, which open the profile on a friend's post.
    private var who: some View {
        let label = HStack(spacing: DSSpacing.s) {
            DSAvatar(name: item.profile.username, colorHex: item.profile.avatarColor, photoURL: item.profile.photoURL)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.isMine ? "You" : item.profile.username)
                    .dsText(.body, weight: .semibold)
                    .foregroundStyle(DSColor.textPrimary)
                Text(PostStatusLabel.text(takenAt: item.post.takenAt, nightIsLive: false, now: now))
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
            }
            .lineLimit(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.isMine ? "You" : "@" + item.profile.username), "
                            + PostStatusLabel.spokenText(takenAt: item.post.takenAt, nightIsLive: false, now: now))
        return Group {
            if let openProfile = actions.openProfile {
                Button(action: openProfile) { label }
                    .buttonStyle(DSPlainButtonStyle())
                    .accessibilityHint("Opens the profile")
            } else {
                label
            }
        }
    }

    private var menu: some View {
        Menu {
            if item.isMine {
                Button("Delete photo", role: .destructive, action: actions.delete)
            } else {
                Button("Report photo", action: actions.report)
                Button(role: .destructive, action: actions.block) {
                    // Verbatim, so an underscore in a username is never read as Markdown.
                    Text(verbatim: "Block @\(item.profile.username)")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .dsText(.body, weight: .semibold)
                .foregroundStyle(DSColor.textSecondary)
                .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More options")
    }

    // MARK: - Under the photo

    private var footer: some View {
        let count = social.commentCount ?? 0
        return HStack(spacing: DSSpacing.xs) {
            ReactionPills(counts: social.counts, mine: social.mine, bump: bump, onReact: actions.react)
            Spacer(minLength: DSSpacing.xs)
            Button(action: actions.openThread) {
                HStack(spacing: DSSpacing.xxs) {
                    Image(systemName: "bubble.left")
                    if count > 0 {
                        Text("\(count)")
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(count)))
                    }
                }
                .dsText(.footnote, weight: .semibold)
                .socialPill()
            }
            .buttonStyle(DSPlainButtonStyle())
            .fixedSize()
            .accessibilityLabel(social.commentCount == nil ? "Comments" : (count == 1 ? "1 comment" : "\(count) comments"))
            .accessibilityHint("Opens the comments")
        }
    }

    /// The newest comment in one line under the photo, as BeReal does; it opens the rest.
    private func latest(_ comment: ThreadComment) -> some View {
        Button(action: actions.openThread) {
            HStack(alignment: .firstTextBaseline, spacing: DSSpacing.xs) {
                Text(CommentWords.attributed(comment, withName: true))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text(FriendNightFormat.ago(now.timeIntervalSince(comment.at)))
                    .foregroundStyle(DSColor.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .dsText(.footnote)
            .frame(maxWidth: .infinity, minHeight: DSSize.rowCompact, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityLabel("Latest comment, @\(comment.username): \(comment.text)")
        .accessibilityHint("Opens the comments")
    }

    // MARK: - Actions

    /// A double tap: 🍻 (never taking it back), a light tap, a pulse on its pill and the pop.
    private func doubleTap() {
        services.haptic(.light)
        if social.mine != PhotoDoubleTap.reaction {
            actions.react(PhotoDoubleTap.reaction)
        }
        bump = ReactionBump(reaction: PhotoDoubleTap.reaction, id: (bump?.id ?? 0) &+ 1)
    }

    /// "@mariana's photo, Margarita, drink 3, BAC 0.061 percent, live, 4 minutes ago".
    private func photoText(live: Bool) -> String {
        let who = item.isMine ? "Your photo" : "@\(item.profile.username)'s photo"
        let when = PostStatusLabel.spokenText(takenAt: item.post.takenAt, nightIsLive: live, now: now)
        return "\(who), \(PhotoStamp(item.post).spokenText), \(when)"
    }
}
