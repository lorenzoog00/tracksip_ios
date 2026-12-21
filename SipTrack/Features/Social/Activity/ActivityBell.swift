import SwiftUI

/// The bell at the right of Social's top row (`LiveNightPillSlot`), opening the activity
/// list: a round glass button with what came in since it was last opened, in red at its
/// corner. When something new arrives it rings: the bell swings and the count pops, neither
/// under Reduce Motion. It never vibrates: nothing the user did rang it.
struct ActivityBellButton: View {
    /// The glass circle.
    static let diameter: CGFloat = 36
    /// The touch area round it.
    static let touchSize = DSSize.touchTarget

    let action: () -> Void

    @EnvironmentObject private var activity: ActivityStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ActivityBellFace(count: activity.unseenCount, rings: activity.arrivals, reduceMotion: reduceMotion)
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel(ActivityText.bellLabel(activity.unseenCount))
        // The glyph keeps its size at every text size, as the tab bar's icons do.
        .accessibilityShowsLargeContentViewer {
            Label(ActivityText.bellLabel(activity.unseenCount), systemImage: "bell.fill")
        }
    }
}

/// The bell as drawn, from what it is given: the glyph in its glass circle, the count at its
/// top right, and the ring each time `rings` changes. The bell swings from its top, ±14°
/// dying away over 0.6 s, and the count goes 1 → 1.25 → 1.
private struct ActivityBellFace: View {
    let count: Int
    /// `ActivityStore.arrivals`: +1 for each ring.
    let rings: Int
    let reduceMotion: Bool

    /// The bell's tilt in degrees, and the count's scale.
    private nonisolated struct Ring {
        var angle: Double = 0
        var scale: CGFloat = 1
    }

    var body: some View {
        Image(systemName: "bell.fill")
            .dsText(.body, weight: .semibold)
            .dynamicTypeSize(.large)
            .keyframeAnimator(initialValue: Ring(), trigger: rings) { bell, ring in
                bell.rotationEffect(.degrees(ring.angle), anchor: .top)
            } keyframes: { _ in
                KeyframeTrack(\.angle) {
                    LinearKeyframe(reduceMotion ? 0 : 14, duration: 0.1, timingCurve: .easeOut)
                    LinearKeyframe(reduceMotion ? 0 : -14, duration: 0.15, timingCurve: .easeInOut)
                    LinearKeyframe(reduceMotion ? 0 : 7, duration: 0.13, timingCurve: .easeInOut)
                    LinearKeyframe(reduceMotion ? 0 : -3, duration: 0.11, timingCurve: .easeInOut)
                    LinearKeyframe(0, duration: 0.11, timingCurve: .easeInOut)
                }
            }
            .frame(width: ActivityBellButton.diameter, height: ActivityBellButton.diameter)
            .modifier(AppTabBarMaterial())
            .overlay(alignment: .topTrailing) {
                // On the overlay, which is always there, so the count that arrives with the
                // ring pops too.
                badge
                    .keyframeAnimator(initialValue: Ring(), trigger: rings) { content, ring in
                        content.scaleEffect(ring.scale)
                    } keyframes: { _ in
                        KeyframeTrack(\.scale) {
                            LinearKeyframe(reduceMotion ? 1 : 1.25, duration: 0.15, timingCurve: .easeOut)
                            LinearKeyframe(1, duration: 0.25, timingCurve: .easeInOut)
                        }
                    }
                    .offset(x: 6, y: -4)
            }
            .frame(width: ActivityBellButton.touchSize, height: ActivityBellButton.touchSize)
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private var badge: some View {
        if count > 0 {
            ActivityBadge(count: count)
        }
    }
}

/// The red count of what's new, "99+" past 99: on the bell, and on Social's tab in the bar,
/// alike.
struct ActivityBadge: View {
    let count: Int

    var body: some View {
        Text(ActivityFeed.badgeText(count))
            .dsText(.caption, weight: .bold, color: DSColor.textPrimary)
            .dynamicTypeSize(.large)
            .padding(.horizontal, DSSpacing.xxs)
            .frame(minWidth: DSSize.badge, minHeight: DSSize.badge)
            .background(DSColor.danger, in: Capsule())
    }
}
