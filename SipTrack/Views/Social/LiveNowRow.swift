import SwiftUI

/// The Live now row's measurements, apart from the view so they can be checked.
nonisolated enum LiveNowLayout {
    static let avatarSize: CGFloat = 48
    static let ringWidth: CGFloat = 2.5
    /// Between the avatar and its ring.
    static let ringGap: CGFloat = 2
    /// The avatar with its ring around it: 57 pt.
    static var ringDiameter: CGFloat { avatarSize + 2 * (ringGap + ringWidth) }
    /// The feed's side margin: the row scrolls edge to edge across it, and its first ring
    /// starts on it.
    static let margin: CGFloat = 16
    /// Every column is this wide at the default text size, whatever the name, so the gaps
    /// are even on every phone: five fit on a 375 pt screen with the sixth peeking in.
    static let baseColumnWidth: CGFloat = 64
    /// The names stop growing at xxxLarge, so their columns stop at this.
    static let maxColumnWidth: CGFloat = 88
    static let columnSpacing: CGFloat = 4

    /// The column width for the text size. `scaled` is `baseColumnWidth` scaled with
    /// caption2; never narrower than the default (the ring must fit), never past the cap.
    static func columnWidth(scaled: CGFloat) -> CGFloat {
        guard scaled.isFinite else { return baseColumnWidth }
        return min(max(scaled, baseColumnWidth), maxColumnWidth)
    }

    /// The row's side inset, so the first ring's outer edge sits on the feed's 16 pt edge
    /// even though each ring is centred in a wider column. Never negative.
    static func sideInset(columnWidth: CGFloat) -> CGFloat {
        max(0, margin - (columnWidth - ringDiameter) / 2)
    }
}

/// Friends out tonight, above the photos, like story rings: a green ring while their
/// night is live; dimmed with a grey ring once it has ended (for 24 hours), live first.
/// This is how a friend who is out but hasn't posted stays in sight. Tapping one opens
/// their night.
struct LiveNowRow: View {
    /// `PhotoFeedOrdering.liveRow`: one per friend, live first, then recently ended.
    let items: [FeedItem]
    let now: Date
    let onOpen: (FeedItem) -> Void

    /// How wide each column is, growing with the text size (capped in `LiveNowLayout`).
    @ScaledMetric(relativeTo: .caption2) private var scaledColumnWidth: CGFloat = LiveNowLayout.baseColumnWidth

    /// "Live now" only while someone in the row is live; when every night shown has
    /// ended, "Out earlier".
    private var heading: String {
        LiveNowHeading.title(anyLive: items.contains { $0.night.isLive(now: now) })
    }

    var body: some View {
        let column = LiveNowLayout.columnWidth(scaled: scaledColumnWidth)
        VStack(alignment: .leading, spacing: 8) {
            Text(heading)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppColors.textSecondary)
                .textCase(.uppercase)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: LiveNowLayout.columnSpacing) {
                    ForEach(items) { item in
                        friend(item, column: column)
                    }
                }
                .padding(.horizontal, LiveNowLayout.sideInset(columnWidth: column))
            }
            .padding(.horizontal, -LiveNowLayout.margin)
        }
    }

    private func friend(_ item: FeedItem, column: CGFloat) -> some View {
        let live = item.night.isLive(now: now)
        return Button { onOpen(item) } label: {
            VStack(spacing: 4) {
                AvatarView(profile: item.profile, size: LiveNowLayout.avatarSize)
                    // Ended: dimmed, so live friends stand out.
                    .opacity(live ? 1 : 0.55)
                    .padding(LiveNowLayout.ringGap + LiveNowLayout.ringWidth)
                    .overlay {
                        Circle()
                            .strokeBorder(live ? AppColors.success : AppColors.textTertiary,
                                          lineWidth: LiveNowLayout.ringWidth)
                    }
                // Capped at xxxLarge so a name stays readable in the row, and cut to its
                // column; the full @username is in the button's VoiceOver label.
                Text(item.profile.username)
                    .font(.caption2)
                    .foregroundStyle(live ? AppColors.text : AppColors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .padding(.horizontal, 2)
            }
            .frame(width: column)
            .frame(minHeight: 44)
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
