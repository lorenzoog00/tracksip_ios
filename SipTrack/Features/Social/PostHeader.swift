import SwiftUI

/// Who posted and when: the avatar and the name (they open the profile on a friend's post),
/// and under the name a green "● Live" while their night is on (it opens the night), then how
/// long ago. `trailing` sits at the end: ⋯ on the feed, ✕ on an opened photo.
struct PostHeader<Trailing: View>: View {
    let item: PhotoFeedItem
    let now: Date
    /// nil where the night can't be opened from (an opened photo): "Live" is then only words.
    var openNight: (() -> Void)? = nil
    /// nil on my own posts: there is no profile of mine to open from here.
    var openProfile: (() -> Void)? = nil
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        let live = item.night.isLive(now: now)
        HStack(spacing: DSSpacing.s) {
            who
            VStack(alignment: .leading, spacing: 0) {
                name
                HStack(spacing: DSSpacing.xxs) {
                    if live {
                        if let openNight {
                            Button(action: openNight) { liveLabel }
                                .buttonStyle(DSPlainButtonStyle())
                                .dsTouchTarget(height: DSTextStyle.footnote.size)
                                .accessibilityHint("Opens the night")
                        } else {
                            liveLabel
                        }
                        Text(verbatim: "·")
                            .accessibilityHidden(true)
                    }
                    Text(PostStatusLabel.text(takenAt: item.post.takenAt, nightIsLive: false, now: now))
                        .accessibilityLabel(PostStatusLabel.spokenText(takenAt: item.post.takenAt,
                                                                       nightIsLive: false, now: now))
                }
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing()
        }
    }

    private var liveLabel: some View {
        HStack(spacing: DSSpacing.xxs) {
            LiveDot()
            Text("Live")
                .dsText(.footnote, weight: .semibold)
                .foregroundStyle(DSColor.success)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live")
    }

    private var who: some View {
        Group {
            if let openProfile {
                Button(action: openProfile) { avatar }
                    .buttonStyle(DSPlainButtonStyle())
                    .accessibilityLabel("@\(item.profile.username)")
                    .accessibilityHint("Opens the profile")
            } else {
                avatar.accessibilityHidden(true)
            }
        }
    }

    private var avatar: some View {
        DSAvatar(name: item.profile.username, colorHex: item.profile.avatarColor, photoURL: item.profile.photoURL)
    }

    private var name: some View {
        let label = Text(item.isMine ? "You" : item.profile.username)
            .dsText(.body, weight: .semibold)
            .foregroundStyle(DSColor.textPrimary)
            .lineLimit(1)
        return Group {
            if let openProfile {
                Button(action: openProfile) { label }
                    .buttonStyle(DSPlainButtonStyle())
                    .accessibilityHidden(true)
            } else {
                label
            }
        }
    }
}

/// A post's big photo, small and tilted: the earlier photos stacked on a post, and the two
/// photos of a ¡Salud!.
struct PostThumb: View {
    let post: PhotoPost
    let width: CGFloat

    var body: some View {
        PostPhotoThumb(post: post, width: width)
            .frame(width: width, height: width * 4 / 3)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous)
                    .strokeBorder(DSColor.textPrimary, lineWidth: DSSize.hairline)
            }
            .accessibilityHidden(true)
    }
}

/// The earlier photos of the same night, stacked in a corner of a post: up to two, tilted,
/// and "+3" for the rest. Who posted them and when are in the post's own label.
struct EarlierPhotosStack: View {
    let posts: [PhotoPost]

    private static var shown: Int { 2 }

    var body: some View {
        let front = Array(posts.prefix(Self.shown))
        let more = posts.count - front.count
        ZStack(alignment: .bottomTrailing) {
            ForEach(Array(front.enumerated().reversed()), id: \.element.id) { index, post in
                PostThumb(post: post, width: DSSize.avatar)
                    .rotationEffect(.degrees(index == 0 ? -6 : 8))
                    .offset(x: CGFloat(index) * DSSpacing.s)
            }
            if more > 0 {
                Text(verbatim: "+\(more)")
                    .dsText(.footnote, weight: .bold)
                    .foregroundStyle(DSColor.textPrimary)
                    .padding(.horizontal, DSSpacing.xxs)
                    .background(DSColor.background, in: Capsule())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(posts.count == 1 ? "1 earlier photo from this night"
                                             : "\(posts.count) earlier photos from this night")
    }
}

/// The head of an opened photo: who and when with ✕ to close, then the photos, double tapped
/// for 🍻 like on the feed. The reactions and comments follow it (`CommentsSheetContent`).
struct OpenedPhotoLead: View {
    let item: PhotoFeedItem
    let now: Date
    /// My reaction on it: a double tap never takes 🍻 back.
    let mine: Reaction?
    var earlier: [PhotoPost] = []
    var react: (Reaction) -> Void = { _ in }
    var zoom: (Bool) -> Void = { _ in }
    let close: () -> Void

    @Environment(\.socialServices) private var services
    @State private var pop = 0

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            PostHeader(item: item, now: now) {
                DSIconButton(systemName: "xmark", label: "Close", action: close)
            }
            VStack(spacing: .zero) {
                PostPhoto(post: item.post, accessibilityText: photoText, pop: pop,
                          onDoubleTap: doubleTap, onZoom: zoom, earlier: earlier)
                    .zIndex(1)
                PostStamp(row: PostStampRow(item.post, night: item.night))
            }
            .zIndex(1)
        }
        .padding(.top, DSSpacing.m)
    }

    private func doubleTap() {
        services.haptic(.light)
        if mine != PhotoDoubleTap.reaction { react(PhotoDoubleTap.reaction) }
        pop &+= 1
    }

    private var photoText: String {
        let who = item.isMine ? "Your photo" : "@\(item.profile.username)'s photo"
        let when = PostStatusLabel.spokenText(takenAt: item.post.takenAt, nightIsLive: item.night.isLive(now: now), now: now)
        return "\(who), \(when)"
    }
}
