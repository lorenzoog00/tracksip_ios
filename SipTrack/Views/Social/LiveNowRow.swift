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

/// What a Live now bubble says under the name once the night has ended.
nonisolated enum LiveNowLabel {
    /// "ended now", "ended 12m", "ended 2h".
    static func ended(since end: Date, now: Date) -> String {
        let minutes = FriendNightFormat.wholeMinutes(now.timeIntervalSince(end))
        if minutes < 1 { return "ended now" }
        if minutes < 60 { return "ended \(minutes)m" }
        return "ended \(minutes / 60)h"
    }
}

/// Friends out tonight, above the photos, like story rings: a green ring and their BAC
/// in its stage colour while their night is live; dimmed with a grey ring and "ended 2h"
/// once it has ended (for 24 hours), live first. Never ordered by BAC, and nothing
/// compares friends (App Store 1.4.3). This is how a friend who is out but hasn't posted
/// stays in sight. Tapping one shows their night in a half sheet.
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
                status(item, live: live)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            .frame(width: column)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel(spokenLabel(item, live: live))
        .accessibilityHint("Shows their night")
    }

    /// Live: their BAC now, in its stage colour. Ended: how long ago.
    @ViewBuilder
    private func status(_ item: FeedItem, live: Bool) -> some View {
        if live {
            let bac = item.night.bac(at: now)
            Text(FriendNightFormat.bac(bac))
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(IntoxicationStage.stage(for: bac).color)
        } else {
            Text(LiveNowLabel.ended(since: item.night.endedAt ?? item.night.lastDrinkAt, now: now))
                .font(.caption2)
                .foregroundStyle(AppColors.textTertiary)
        }
    }

    /// "@ana, live, BAC 0.061" or "@ana, ended 2h ago".
    private func spokenLabel(_ item: FeedItem, live: Bool) -> String {
        let who = "@\(item.profile.username)"
        if live { return "\(who), live, BAC \(FriendNightFormat.bac(item.night.bac(at: now)))" }
        let ended = item.night.endedAt ?? item.night.lastDrinkAt
        let ago = FriendNightFormat.ago(now.timeIntervalSince(ended))
        return ago == "just now" ? "\(who), ended just now" : "\(who), ended \(ago)"
    }
}

// MARK: - A friend's night at a glance

/// The half sheet's words, apart from the view so they can be checked.
nonisolated enum FriendNightPeek {
    /// "2 × Beer · 1 × Tequila", in the order each was first had.
    static func drinkSummary(_ names: [String]) -> String {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for name in names {
            if counts[name] == nil { order.append(name) }
            counts[name, default: 0] += 1
        }
        return order.map { "\(counts[$0] ?? 0) × \($0)" }.joined(separator: " · ")
    }

    /// "1 drink", "3 drinks".
    static func total(_ count: Int) -> String {
        count == 1 ? "1 drink" : "\(count) drinks"
    }
}

/// A friend's night from the Live now row, in a half sheet over the feed (pull it up for
/// all of it): who and whether they're out, their BAC now in its stage colour, the night's
/// curve, the drinks so far, and "Open night" for the whole night screen.
struct FriendNightPeekSheet: View {
    let item: FeedItem
    /// "Open night": the sheet closes and the night screen opens.
    let onOpenNight: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header(now: now)
                    bacNow(now: now)
                    if !item.night.drinks.isEmpty {
                        NightBACChartCard(data: NightBACChartData(shared: item.night, now: now))
                        drinks
                    }
                    openButton
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(AppColors.background)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(AppColors.background)
    }

    private func header(now: Date) -> some View {
        let live = item.night.isLive(now: now)
        return HStack(spacing: 12) {
            AvatarView(profile: item.profile, size: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "@\(item.profile.username)")
                    .font(.headline)
                    .foregroundStyle(AppColors.text)
                    .lineLimit(1)
                Text(status(live: live, now: now))
                    .font(.subheadline)
                    .foregroundStyle(live ? AppColors.success : AppColors.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Live · 1h 35m" or "Ended 2h ago".
    private func status(live: Bool, now: Date) -> String {
        if live {
            return "Live · \(FriendNightFormat.duration(now.timeIntervalSince(item.night.startedAt)))"
        }
        let ago = FriendNightFormat.ago(now.timeIntervalSince(item.night.endedAt ?? item.night.lastDrinkAt))
        return ago == "just now" ? "Ended just now" : "Ended \(ago)"
    }

    private func bacNow(now: Date) -> some View {
        let bac = item.night.bac(at: now)
        return VStack(alignment: .leading, spacing: 2) {
            Text(FriendNightFormat.bac(bac))
                .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(IntoxicationStage.stage(for: bac).color)
            Text("BAC now")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppColors.textSecondary)
                .textCase(.uppercase)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("BAC now, \(FriendNightFormat.bac(bac))")
    }

    private var drinks: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(FriendNightPeek.total(item.night.drinkCount))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppColors.textSecondary)
                .textCase(.uppercase)
            Text(FriendNightPeek.drinkSummary(item.night.drinks.map(\.name)))
                .font(.body)
                .foregroundStyle(AppColors.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var openButton: some View {
        Button(action: onOpenNight) {
            Text("Open night")
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 50)
                .contentShape(Capsule())
        }
        .buttonStyle(GoldOutlineButtonStyle())
        .accessibilityHint("Shows their whole night")
    }
}

