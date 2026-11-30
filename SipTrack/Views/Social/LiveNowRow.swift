import SwiftUI

/// Friends out tonight, above the photos, like story rings: a green ring while their
/// night is live, grey once it has ended (for 24 hours), live first. This is how a friend
/// who is out but hasn't posted stays in sight. Tapping one opens their night.
struct LiveNowRow: View {
    /// `PhotoFeedOrdering.liveRow`: one per friend, live first, then recently ended.
    let items: [FeedItem]
    let now: Date
    let onOpen: (FeedItem) -> Void

    private static let avatarSize: CGFloat = 36
    private static let ringWidth: CGFloat = 2
    /// Between the avatar and its ring.
    private static let ringGap: CGFloat = 2
    /// The feed's side margin; the row scrolls edge to edge across it.
    private static let margin: CGFloat = 16
    /// How wide a name may run, growing with the text size (capped below).
    @ScaledMetric(relativeTo: .caption2) private var nameWidth: CGFloat = 72
    /// The names stop growing at xxxLarge, so their room does too.
    private static let maxNameWidth: CGFloat = 96

    /// "Live now" only while someone in the row is live; when every night shown has
    /// ended, "Earlier tonight".
    private var heading: String {
        LiveNowHeading.title(anyLive: items.contains { $0.night.isLive(now: now) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppColors.textSecondary)
                .textCase(.uppercase)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(items) { item in
                        friend(item)
                    }
                }
                .padding(.horizontal, Self.margin)
            }
            .padding(.horizontal, -Self.margin)
        }
    }

    private func friend(_ item: FeedItem) -> some View {
        let live = item.night.isLive(now: now)
        return Button { onOpen(item) } label: {
            VStack(spacing: 4) {
                AvatarView(profile: item.profile, size: Self.avatarSize)
                    .padding(Self.ringGap + Self.ringWidth)
                    .overlay {
                        Circle()
                            .strokeBorder(live ? AppColors.success : AppColors.textTertiary,
                                          lineWidth: Self.ringWidth)
                    }
                // Capped at xxxLarge so a name stays readable in the row; the full
                // @username is in the button's VoiceOver label.
                Text(item.profile.username)
                    .font(.caption2)
                    .foregroundStyle(live ? AppColors.text : AppColors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(maxWidth: min(nameWidth, Self.maxNameWidth))
            }
            .frame(minWidth: 56, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel(spokenLabel(item, live: live))
        .accessibilityHint("Opens their night")
    }

    /// "@ana, live" or "@ana, ended 2h ago".
    private func spokenLabel(_ item: FeedItem, live: Bool) -> String {
        let who = "@\(item.profile.username)"
        if live { return "\(who), live" }
        let ended = item.night.endedAt ?? item.night.lastDrinkAt
        let ago = FriendNightFormat.ago(now.timeIntervalSince(ended))
        return ago == "just now" ? "\(who), ended just now" : "\(who), ended \(ago)"
    }
}
