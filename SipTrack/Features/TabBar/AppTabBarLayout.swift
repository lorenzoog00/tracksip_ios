import SwiftUI

/// The bar's measurements.
nonisolated enum AppTabBarLayout {
    /// The capsule's height.
    static let height: CGFloat = 64
    /// How far above the bar the page fades out (`AppTabBarBackdrop`).
    static let fadeHeight: CGFloat = 28
    /// From each side of the screen.
    static let sideInset: CGFloat = 16
    /// The centre button, inside the capsule like the tabs.
    static let centerSize: CGFloat = 48
    /// The post-drink ring round the camera (`PhotoNudgeRing`), and how far its soft ring
    /// breathes out: both stay inside the capsule's height.
    static let cameraRingSize: CGFloat = 56
    static let cameraRingPulse: CGFloat = 1.12
    /// The centre button with its name under it.
    static let namedCenterSize: CGFloat = 34
    /// A tab's icon, its slot above the name and the gap between them. Fixed, as a system
    /// tab bar's: only the names follow the text size.
    static let iconSize: CGFloat = 20
    static let centerIconSize: CGFloat = 21
    static let iconSlot: CGFloat = 28
    static let labelSpacing: CGFloat = 3
    /// The pill behind the open tab: white at this opacity.
    static let pillOpacity: Double = 0.12

    /// Between the bar and the bottom of the safe area: just clear of a home indicator,
    /// whose own room already lifts the bar off the edge; 12 pt on a phone with a Home
    /// button, where the safe area ends at the edge of the screen.
    static func bottomMargin(overHomeIndicator: Bool) -> CGFloat {
        overHomeIndicator ? 4 : 12
    }

    /// The room toasts keep above the bottom of the safe area while the bar shows: the bar,
    /// its centre button and nudge ring inside it, and the margin under it.
    static func toastRoom(margin: CGFloat) -> CGFloat {
        height + margin
    }

    /// The tabs' names follow Dynamic Type up to xxxLarge; at the accessibility sizes only
    /// the icons show, each named for VoiceOver and the Large Content Viewer.
    static func showsLabels(at size: DynamicTypeSize) -> Bool {
        !size.isAccessibilitySize
    }

    /// A touch let go within this, without sliding, is a tap.
    static let tapLimit: TimeInterval = 0.4
    /// How far along the bar a finger goes before it is sliding.
    static let slideDistance: CGFloat = 12
    /// A slide let go at this many points a second or more is a flick.
    static let flickSpeed: CGFloat = 200
    /// A slide over within this is fast enough to judge by its average speed.
    static let flickTime: TimeInterval = 0.25
    /// How long the mark stays lifted from the moment a finger comes down, so a quick tap
    /// still shows it rise before it settles.
    static let liftTime: TimeInterval = 0.18
    /// How much bigger a tab draws under the lens.
    static let lensMagnification: CGFloat = 1.1
    /// How far the lens reaches past the pill all round.
    static let lensGrowth: CGFloat = 4
    /// Letting go further above the bar than this picks nothing.
    static let reach: CGFloat = 120
    /// The bar's own padding at each end of its slots.
    static let rowPadding: CGFloat = 6
    /// What is in each slot, left to right; nil is the centre.
    static let tabs: [AppTab?] = [.social, .home, nil, .search, .settings]
    static let centerSlot = 2
    static var slots: Int { tabs.count }

    static func slotWidth(barWidth: CGFloat) -> CGFloat {
        max(0, barWidth - 2 * rowPadding) / CGFloat(slots)
    }

    /// The slot under a finger at `x` along the bar: 0 and 1 are Social and Nights, 2 the
    /// centre, 3 and 4 Search and Settings. A finger past either end stays on the last one.
    static func slot(at x: CGFloat, barWidth: CGFloat) -> Int {
        let width = slotWidth(barWidth: barWidth)
        guard width > 0 else { return 0 }
        return min(slots - 1, max(0, Int((x - rowPadding) / width)))
    }

    /// The slot a slide from `start` is on: the one under the finger.
    ///
    /// Sliding off the open tab takes less. A flick (`speed`) goes to the tab beside however
    /// short it is, and a slower slide once it is a little past the middle. Neither does the
    /// centre by itself: it starts a night or opens the camera, so a flick goes past it to
    /// the next tab and a slide has to reach it. From any other tab nothing is guessed, or a
    /// tap that slips would open the wrong one.
    static func slot(from start: CGFloat, to x: CGFloat, speed: CGFloat = 0, open: Int,
                     barWidth: CGFloat) -> Int {
        let under = slot(at: x, barWidth: barWidth)
        guard slot(at: start, barWidth: barWidth) == open else { return under }
        let moved = x - start
        let step = moved > 0 ? 1 : -1
        let along = CGFloat(step)

        if abs(moved) > slideDistance, speed * along >= flickSpeed {
            var next = under == open ? open + step : under
            if next == centerSlot { next += step }
            return tabs.indices.contains(next) ? next : under
        }

        let width = slotWidth(barWidth: barWidth)
        let pastMiddle = (x - slotCenter(open, barWidth: barWidth)) * along
        let next = open + step
        guard under == open, next != centerSlot, tabs.indices.contains(next),
              abs(moved) >= width * 0.3, pastMiddle >= width * 0.2 else { return under }
        return next
    }

    static func slot(of tab: AppTab) -> Int {
        tabs.firstIndex(of: tab) ?? 0
    }

    /// The middle of a slot, along the bar.
    static func slotCenter(_ slot: Int, barWidth: CGFloat) -> CGFloat {
        rowPadding + (CGFloat(slot) + 0.5) * slotWidth(barWidth: barWidth)
    }

    /// Whether a finger `y` down from the bar's top is still close enough to pick.
    static func reaches(y: CGFloat) -> Bool {
        y > -reach
    }

    /// The pill behind the open tab, as far from the bar's edges all round.
    static func pillSize(barWidth: CGFloat) -> CGSize {
        CGSize(width: slotWidth(barWidth: barWidth), height: height - 2 * rowPadding)
    }

    /// The lens: the pill grown by `lensGrowth` all round, just inside the bar.
    static func lensSize(barWidth: CGFloat) -> CGSize {
        let pill = pillSize(barWidth: barWidth)
        return CGSize(width: pill.width + 2 * lensGrowth, height: pill.height + 2 * lensGrowth)
    }

    /// How much the pill is scaled each way: into the lens once lifted.
    static func markScale(lifted: Bool, barWidth: CGFloat) -> CGSize {
        let pill = pillSize(barWidth: barWidth), lens = lensSize(barWidth: barWidth)
        guard lifted, pill.width > 0 else { return CGSize(width: 1, height: 1) }
        return CGSize(width: lens.width / pill.width, height: lens.height / pill.height)
    }

    /// Whether a finger landing lifts the mark at once. Not on the centre, an action and no
    /// tab to rest on, where it shows as pressed; nor under Reduce Motion, where a tap would
    /// only flash it. There the lens waits for a slide.
    static func liftsOnTouch(overCenter: Bool, reduceMotion: Bool) -> Bool {
        !overCenter && !reduceMotion
    }

    /// The middle of the lifted mark for a finger at `fingerX`: on the middle of the slot
    /// under it until the finger slides, so a tap lifts the tab it lands on and has nowhere
    /// to go when let go; under the finger once it slides, no further than the middle of
    /// the first and last tabs, where the lens is as far from the bar's end as from its top.
    static func liftedX(fingerX: CGFloat, slid: Bool, barWidth: CGFloat) -> CGFloat {
        guard slid else { return slotCenter(slot(at: fingerX, barWidth: barWidth), barWidth: barWidth) }
        return min(max(fingerX, slotCenter(0, barWidth: barWidth)), slotCenter(slots - 1, barWidth: barWidth))
    }

    /// How long letting go waits before the lens settles, having been down for `held`.
    static func settleDelay(held: TimeInterval) -> TimeInterval {
        min(liftTime, max(0, liftTime - held))
    }

    /// The tab that reads as chosen: the open one, or while the lens is up the one under it,
    /// as a system bar lights the tab its lens is over. None while the lens is over the
    /// centre, which is no tab: the open one lighting up again at the far side of the bar,
    /// between two others, read as a flicker.
    static func litTab(lensSlot: Int?, selected: AppTab) -> AppTab? {
        guard let lensSlot, tabs.indices.contains(lensSlot) else { return selected }
        return tabs[lensSlot]
    }

    /// The room a page still needs at its end to stop where the bar starts, given where its
    /// safe area ends down the screen (`endsAboveAppTabBar`). None while the bar is hidden.
    static func missingRoom(pageBottom: CGFloat?, barTop: CGFloat?) -> CGFloat {
        guard let pageBottom, let barTop else { return 0 }
        return max(0, pageBottom - barTop)
    }

    /// The bar shows unless a screen has hidden it (`hidesAppTabBar`) or the keyboard is up:
    /// it never rides above the keyboard.
    static func shows(hiddenByScreen: Bool, keyboardUp: Bool) -> Bool {
        !hiddenByScreen && !keyboardUp
    }
}
