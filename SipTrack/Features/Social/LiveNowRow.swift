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
    static let margin: CGFloat = DSSpacing.m
    /// Every column is this wide at the default text size, whatever the name, so the gaps
    /// are even on every phone: five fit on a 375 pt screen with the sixth peeking in.
    static let baseColumnWidth: CGFloat = 64
    /// The names stop growing at xxxLarge, so their columns stop at this.
    static let maxColumnWidth: CGFloat = 88
    static let columnSpacing: CGFloat = DSSpacing.xxs
    /// An ended night's avatar, so live friends stand out.
    static let endedOpacity: Double = 0.55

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
        if minutes < 1 { return String(localized: "ended now") }
        if minutes < 60 { return String(localized: "ended \(minutes)m") }
        return String(localized: "ended \(String(minutes / 60))h")
    }
}

/// Friends out tonight, above the photos, like story rings (R1): while their night is live, a
/// ring and the level's word in the colour of their level, and the green live dot; dimmed with
/// a grey ring and "ended 2h" once it has ended (for 24 hours), live first. Never a BAC number
/// and never an order by drinks or level (App Store 1.4.3). Tapping one shows their night in a
/// half sheet.
struct LiveNowRow: View {
    /// `PhotoFeedOrdering.liveRow`: one per friend, live first, then recently ended.
    let items: [FeedItem]
    let now: Date
    let onOpen: (FeedItem) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var scaledColumnWidth: CGFloat = LiveNowLayout.baseColumnWidth

    var body: some View {
        let column = LiveNowLayout.columnWidth(scaled: scaledColumnWidth)
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text(OutTonightCopy.heading(liveCount: items.filter { $0.night.isLive(now: now) }.count))
                .dsText(.caption)
                .foregroundStyle(DSColor.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: LiveNowLayout.columnSpacing) {
                    ForEach(items) { friend($0, column: column) }
                }
                // A friend goes out, or their night ends and their bubble moves back and dims.
                .animation(reduceMotion ? DSMotion.fade : DSMotion.settle,
                           value: items.map { $0.night.isLive(now: now) ? $0.id : "ended \($0.id)" })
                .padding(.horizontal, LiveNowLayout.sideInset(columnWidth: column))
            }
            .padding(.horizontal, -LiveNowLayout.margin)
        }
    }

    private func friend(_ item: FeedItem, column: CGFloat) -> some View {
        let live = item.night.isLive(now: now)
        let stage = IntoxicationStage.stage(for: item.night.bac(at: now))
        return Button { onOpen(item) } label: {
            VStack(spacing: DSSpacing.xxs) {
                DSAvatar(name: item.profile.username, colorHex: item.profile.avatarColor,
                         photoURL: item.profile.photoURL)
                    .frame(width: LiveNowLayout.avatarSize, height: LiveNowLayout.avatarSize)
                    .scaleEffect(LiveNowLayout.avatarSize / DSSize.avatar)
                    .opacity(live ? 1 : LiveNowLayout.endedOpacity)
                    .avatarRing(live ? stage.color : DSColor.textTertiary)
                    .overlay(alignment: .bottomTrailing) {
                        if live {
                            Circle()
                                .fill(DSColor.success)
                                .frame(width: DSSize.dot * 1.5, height: DSSize.dot * 1.5)
                                .overlay { Circle().strokeBorder(DSColor.background, lineWidth: LiveNowLayout.ringGap) }
                        }
                    }
                // Cut to its column; the full @username is in the VoiceOver label.
                Text(item.profile.username)
                    .dsText(.footnote)
                    .foregroundStyle(live ? DSColor.textPrimary : DSColor.textSecondary)
                    .lineLimit(1)
                Text(live ? stage.name
                          : LiveNowLabel.ended(since: item.night.endedAt ?? item.night.lastDrinkAt, now: now))
                    .dsText(.footnote, weight: live ? .semibold : .regular)
                    .foregroundStyle(live ? stage.color : DSColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: column)
            .frame(minHeight: DSSize.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityLabel(spokenLabel(item, live: live, level: stage.name))
        .accessibilityHint("Shows their night")
    }

    /// "@ana, Buzzed, out for 2 hours" or "@ana, ended 2h ago".
    private func spokenLabel(_ item: FeedItem, live: Bool, level: String) -> String {
        let who = "@\(item.profile.username)"
        if live { return String(localized: "\(who), \(level), \(OutTonightCopy.spokenTimeOut(since: item.night.startedAt, now: now))") }
        let ago = FriendNightFormat.ago(now.timeIntervalSince(item.night.endedAt ?? item.night.lastDrinkAt))
        return ago == String(localized: "just now") ? String(localized: "\(who), ended just now") : String(localized: "\(who), ended \(ago)")
    }
}

extension View {
    /// R1's ring round an avatar, in `color`: the level's, grey once a night has ended. With no
    /// colour (the BAC is hidden) its room is kept, so avatars with and without line up.
    func avatarRing(_ color: Color?) -> some View {
        padding(LiveNowLayout.ringGap + LiveNowLayout.ringWidth)
            .overlay {
                if let color {
                    Circle().strokeBorder(color, lineWidth: LiveNowLayout.ringWidth)
                }
            }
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

    /// "Live · 1h 35m" or "Ended 2h ago"; with its length, "Ended 2h ago · 4h 30m".
    static func status(_ night: SharedNight, now: Date, withLength: Bool = false) -> String {
        if night.isLive(now: now) {
            return String(localized: "Live · \(FriendNightFormat.duration(now.timeIntervalSince(night.startedAt)))")
        }
        let end = night.endedAt ?? night.lastDrinkAt
        let ago = FriendNightFormat.ago(now.timeIntervalSince(end))
        let status = ago == String(localized: "just now") ? String(localized: "Ended just now") : String(localized: "Ended \(ago)")
        return withLength ? "\(status) · \(FriendNightFormat.duration(end.timeIntervalSince(night.startedAt)))" : status
    }
}

/// A friend's night from the Live now row, in a half sheet over the feed (pull it up for all
/// of it): who and whether they're out, their BAC now in its stage colour, the night's curve,
/// the drinks so far, and "Open night" for the whole night screen.
struct FriendNightPeekSheet: View {
    let item: FeedItem
    /// "Open night": the sheet closes and the night screen opens.
    let onOpenNight: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let bac = item.night.bac(at: now)
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.l) {
                    HStack(spacing: DSSpacing.s) {
                        DSAvatar(name: item.profile.username, colorHex: item.profile.avatarColor,
                                 photoURL: item.profile.photoURL, size: .large)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: "@\(item.profile.username)")
                                .dsText(.headline)
                                .foregroundStyle(DSColor.textPrimary)
                                .lineLimit(1)
                            Text(FriendNightPeek.status(item.night, now: now))
                                .dsText(.footnote)
                                .foregroundStyle(item.night.isLive(now: now) ? DSColor.success : DSColor.textSecondary)
                        }
                    }
                    .accessibilityElement(children: .combine)

                    VStack(alignment: .leading, spacing: 0) {
                        Text(BACFormat.text(bac))
                            .dsText(.display)
                            .monospacedDigit()
                            .foregroundStyle(IntoxicationStage.stage(for: bac).color)
                        Text("BAC now")
                            .dsText(.caption)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("BAC now, \(BACFormat.text(bac))")

                    if !item.night.drinks.isEmpty {
                        NightBACChartCard(data: NightBACChartData(shared: item.night, now: now))
                        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                            Text(FriendNightFormat.drinkLabel(item.night.drinkCount))
                                .dsText(.caption)
                                .foregroundStyle(DSColor.textSecondary)
                            Text(FriendNightPeek.drinkSummary(item.night.drinks.map(\.name)))
                                .dsText(.body)
                                .foregroundStyle(DSColor.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }

                    Button("Open night", action: onOpenNight)
                        .buttonStyle(.dsSecondary)
                        .accessibilityHint("Shows their whole night")
                }
                .padding(.horizontal, DSSpacing.l)
                .padding(.vertical, DSSpacing.l)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(DSColor.background)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(DSColor.background)
    }
}
