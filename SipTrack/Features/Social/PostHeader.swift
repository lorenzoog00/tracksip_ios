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
    /// An ended night's card: "ended 2h", as in the out-tonight strip, in place of the photo's time.
    var saysNightEnd = false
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
                    if saysNightEnd && !live {
                        let end = item.night.endedAt ?? item.night.lastDrinkAt
                        let ago = FriendNightFormat.ago(now.timeIntervalSince(end))
                        Text(LiveNowLabel.ended(since: end, now: now))
                            .accessibilityLabel(ago == String(localized: "just now") ? "ended just now" : "ended \(ago)")
                    } else {
                        Text(PostStatusLabel.text(takenAt: item.post.takenAt, nightIsLive: false, now: now))
                            .accessibilityLabel(PostStatusLabel.spokenText(takenAt: item.post.takenAt,
                                                                           nightIsLive: false, now: now))
                    }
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
        // R1: the ring in the level of the photo's BAC; none when its owner hides the BAC.
        DSAvatar(name: item.profile.username, colorHex: item.profile.avatarColor, photoURL: item.profile.photoURL)
            .avatarRing(item.post.bac.map { IntoxicationStage.stage(for: $0).color })
    }

    private var name: some View {
        let label = Text(item.isMine ? String(localized: "You") : item.profile.username)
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

/// A post's big photo, small: the two photos of a ¡Salud!, tilted towards each other.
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
