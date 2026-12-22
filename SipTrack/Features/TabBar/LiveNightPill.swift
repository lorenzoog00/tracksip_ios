import SwiftUI

// MARK: - Live night pill

/// What the live night pill says.
nonisolated enum LiveNightPillText {
    /// How long the night has run: "35m", "1h 29m". A start still ahead (the phone's clock
    /// moved back) reads "0m".
    static func elapsed(since start: Date, now: Date) -> String {
        FriendNightFormat.duration(now.timeIntervalSince(start))
    }

    /// The same for VoiceOver, which reads "1h 29m" letter by letter: "1 hour 29 minutes",
    /// "35 minutes", "2 hours".
    static func spokenElapsed(since start: Date, now: Date) -> String {
        let total = FriendNightFormat.wholeMinutes(now.timeIntervalSince(start))
        let hours = total / 60
        let minutes = total % 60
        let mins = minutes == 1 ? String(localized: "1 minute") : String(localized: "\(minutes) minutes")
        guard hours > 0 else { return mins }
        let hrs = hours == 1 ? String(localized: "1 hour") : String(localized: "\(hours) hours")
        return minutes == 0 ? hrs : "\(hrs) \(mins)"
    }

    /// VoiceOver's label: "Your night, BAC 0.03 percent, 1 hour 29 minutes", then the
    /// driving mode or incognito its icons show.
    static func label(bac: Double, since start: Date, now: Date,
                      drivingMode: Bool, incognito: Bool) -> String {
        var parts = [String(localized: "Your night"), String(localized: "BAC \(BACFormat.spoken(bac, .glance))"), spokenElapsed(since: start, now: now)]
        if drivingMode { parts.append(String(localized: "driving mode")) }
        if incognito { parts.append(String(localized: "incognito")) }
        return parts.joined(separator: ", ")
    }
}

/// The running night at the top of Social, Search and Settings: a live dot, the BAC in its
/// stage colour, how long the night has run and a chevron, with a car on a driving night and
/// a closed eye on an incognito one. A tap opens the night on Nights. Nights' own root shows
/// the fuller card instead.
struct LiveNightPill: View {
    let night: NightEvent
    let bac: Double

    @Environment(Router.self) private var router

    /// The live dot's halo takes a little more room than the chevron at the other end.
    private static let leadingInset: CGFloat = 14

    var body: some View {
        // Each update lands a second past the minute, so the whole minutes counted from it
        // never come up one short by a rounding error.
        TimelineView(.periodic(from: night.startTime.addingTimeInterval(1), by: 60)) { context in
            Button {
                router.pendingEventRoute = .event(night.id)
            } label: {
                pill(now: context.date)
            }
            .buttonStyle(HubCardPressStyle())
            .accessibilityLabel(LiveNightPillText.label(bac: bac, since: night.startTime, now: context.date,
                                                        drivingMode: night.drivingMode,
                                                        incognito: night.isIncognito))
            .accessibilityHint("Opens your night")
        }
    }

    private func pill(now: Date) -> some View {
        let stage = IntoxicationStage.stage(for: bac)
        return HStack(spacing: 8) {
            liveDot
            Text(verbatim: BACFormat.percent(bac, .glance))
                .font(.system(.subheadline, design: .rounded, weight: .bold).monospacedDigit())
                .foregroundStyle(stage.color)
            if night.drivingMode {
                flag("car.fill")
            }
            if night.isIncognito {
                flag("eye.slash.fill")
            }
            Text(LiveNightPillText.elapsed(since: night.startTime, now: now))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(DSColor.textSecondary)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .imageScale(.small)
                .foregroundStyle(DSColor.textSecondary)
        }
        // One line, a little smaller at the largest sizes rather than wrapping.
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.leading, Self.leadingInset)
        .padding(.trailing, DSSpacing.s)
        .frame(minHeight: DSSize.touchTarget)
        .dsGlass()
        .contentShape(Capsule())
    }

    /// A still 7 pt green dot in a soft halo.
    private var liveDot: some View {
        Circle()
            .fill(DSColor.success)
            .frame(width: 7, height: 7)
            .background {
                Circle()
                    .fill(DSColor.success.opacity(0.18))
                    .frame(width: 15, height: 15)
            }
    }

    private func flag(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(DSColor.textSecondary)
    }
}

/// Where the pill sits: centred under the status bar or the navigation bar, clear of the
/// content under it.
struct LiveNightPillPlacement: ViewModifier {
    func body(content: Content) -> some View {
        content
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.horizontal, DSSpacing.m)
            .padding(.top, DSSpacing.xxs)
            .padding(.bottom, DSSpacing.xs)
            .frame(maxWidth: .infinity)
    }
}

/// The pill while a night runs; nothing, and no room taken, otherwise. With `bellAction`
/// (Social's root) the row is always there: `SocialTopBar`, the wordmark at its left, the
/// activity bell at its right and the pill, if a night runs, between them.
struct LiveNightPillSlot: View {
    /// What tapping the bell does; nil leaves the pill alone, as on the other roots.
    let bellAction: (() -> Void)?

    @Environment(NightStore.self) private var nightStore
    @Environment(LiveNightController.self) private var liveNight

    /// The bell's circle from the edge of the screen, as the feed's margins.
    private static let bellEdge: CGFloat = DSSpacing.m

    /// The bell's touch area from the edge: it reaches past the circle all round.
    private static var bellPadding: CGFloat {
        bellEdge - (ActivityBellButton.touchSize - ActivityBellButton.diameter) / 2
    }

    init(bellAction: (() -> Void)? = nil) {
        self.bellAction = bellAction
    }

    var body: some View {
        if let bellAction {
            // As tall as the bell's touch area (or the pill), with the pill's own room over
            // and under it, on the screen's black up under the status bar.
            SocialTopBar(trailing: Self.bellPadding) {
                if let night = nightStore.activeEvent {
                    LiveNightPill(night: night, bac: currentBAC(night))
                }
            } bell: {
                ActivityBellButton(action: bellAction)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        } else if let night = nightStore.activeEvent {
            LiveNightPill(night: night, bac: currentBAC(night))
                .modifier(LiveNightPillPlacement())
        }
    }

    private func currentBAC(_ night: NightEvent) -> Double {
        _ = liveNight.bacTick
        return nightStore.currentBAC(for: night.id)
    }
}

extension View {
    /// The live night pill along the top of a tab's root, above its content, while a night
    /// runs. With `bellAction` (Social's feed) the row stays without a night, for the activity
    /// bell at its right.
    func liveNightPill(bellAction: (() -> Void)? = nil) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            LiveNightPillSlot(bellAction: bellAction)
        }
    }
}
