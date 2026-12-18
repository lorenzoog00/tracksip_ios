import Combine
import SwiftUI

// The decisions behind a post on the Social feed, apart from the views so they are tested.

/// Small formatters shared by the feed and a friend's night.
enum FriendNightFormat {
    static func bac(_ value: Double) -> String {
        String(format: "%.3f", max(0, value))
    }

    /// "42m" or "3h 12m".
    nonisolated static func duration(_ interval: TimeInterval) -> String {
        let minutes = wholeMinutes(interval)
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }

    /// "just now", "12m ago", "3h ago".
    nonisolated static func ago(_ interval: TimeInterval) -> String {
        let minutes = wholeMinutes(interval)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        return "\(minutes / 60)h ago"
    }

    /// Whole minutes, 0 for negative or non-finite input, capped at 100 days so the Int
    /// conversion can never trap on a friend's bad data.
    nonisolated static func wholeMinutes(_ interval: TimeInterval) -> Int {
        guard interval.isFinite, interval > 0 else { return 0 }
        return Int(min(interval / 60, 144_000).rounded(.down))
    }

    static func drinkLabel(_ count: Int) -> String {
        count == 1 ? "1 drink" : "\(count) drinks"
    }

    /// Same icon keys as DrinkType; reuse its SF Symbol mapping.
    static func symbol(forIcon icon: String) -> String {
        DrinkType(
            id: "", name: "", defaultVolumeMl: 0, defaultAbv: 0, caloriesPerServing: 0,
            isPreset: false, icon: icon, colorHex: nil
        ).sfSymbol
    }
}

/// The status in a post's header: "● Live · 4m" while the poster's night is still on,
/// otherwise "3h ago"; under a minute "just now" either way.
nonisolated enum PostStatusLabel {
    static func text(takenAt: Date, nightIsLive: Bool, now: Date) -> String {
        let minutes = FriendNightFormat.wholeMinutes(now.timeIntervalSince(takenAt))
        let age = minutes < 1 ? "just now" : (minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h")
        if nightIsLive { return "● Live · \(age)" }
        return minutes < 1 ? age : "\(age) ago"
    }

    /// The live `text` without its dot ("Live · 4m"), for a header that draws `LiveDot`.
    static func liveText(takenAt: Date, now: Date) -> String {
        String(text(takenAt: takenAt, nightIsLive: true, now: now).dropFirst("● ".count))
    }

    /// The same for VoiceOver, which reads "4m" letter by letter: "live, 4 minutes ago".
    static func spokenText(takenAt: Date, nightIsLive: Bool, now: Date) -> String {
        let minutes = FriendNightFormat.wholeMinutes(now.timeIntervalSince(takenAt))
        let age: String
        if minutes < 1 {
            age = "just now"
        } else if minutes < 60 {
            age = minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago"
        } else {
            let hours = minutes / 60
            age = hours == 1 ? "1 hour ago" : "\(hours) hours ago"
        }
        return nightIsLive ? "live, \(age)" : age
    }
}

/// A double tap on a photo: 🍻, with a haptic, a pulse on its pill and a big 🍻 that pops on
/// the photo and fades (the owner's call, 2026-11-30).
nonisolated enum PhotoDoubleTap {
    static let reaction: Reaction = .beer
    /// The VoiceOver action that does the same.
    static let actionName = "React"
}

/// A nudge for one reaction's pill from outside the pills (a double tap): it pulses once.
/// Each nudge has a new `id`, so the same reaction twice pulses twice.
nonisolated struct ReactionBump: Equatable {
    let reaction: Reaction
    let id: Int
}

extension Reaction {
    /// The colour of this reaction's burst.
    var tint: Color {
        switch self {
        case .beer: DSColor.accent
        case .water: DSColor.water
        }
    }

    /// What VoiceOver says for it.
    var spokenName: String {
        switch self {
        case .beer: "Cheers"
        case .water: "Water"
        }
    }
}

/// Pinching a post's photo: it grows under the fingers above the rest of the feed, which
/// dims, and springs back on release. No double-tap zoom: a double tap reacts.
nonisolated struct PhotoPinch: Equatable {
    var scale: CGFloat
    var anchor: UnitPoint

    static let maxScale: CGFloat = 4

    /// Never smaller than the photo, never past `maxScale`.
    static func scale(for magnification: CGFloat) -> CGFloat {
        min(max(magnification, 1), maxScale)
    }

    /// How dark the feed around it goes: deeper as the photo grows, at most 0.75.
    static func dim(for scale: CGFloat) -> Double {
        min(0.75, max(0, Double(scale - 1) * 1.5))
    }
}

/// Which post's photo is being pinched, for the feed around it: that post draws above the
/// others and the feed stops scrolling. Owned by the screen that lists the posts.
final class PhotoZoom: ObservableObject {
    @Published private(set) var postId: String?

    func set(_ id: String, zooming: Bool) {
        if zooming {
            if postId != id { postId = id }
        } else if postId == id {
            postId = nil
        }
    }
}

/// Holding a post's big photo shows it whole: the small photo fades out once the finger has
/// been down `minimumPress`, and comes back the moment it lifts. VoiceOver's action does the
/// same until the photo loses focus. Each viewer's own.
nonisolated enum PostWholePhoto {
    static let minimumPress: Duration = .milliseconds(250)
    /// The small photo's fade out and back; none under Reduce Motion.
    static let fade: TimeInterval = 0.15

    /// `minimumPress` in seconds, for an animation's delay.
    static var minimumPressSeconds: TimeInterval {
        let parts = minimumPress.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }

    /// Whether the small photo is out of sight: the big one held or pinched, or VoiceOver
    /// showing it whole. Never on a post without a small photo.
    static func hidesInset(hasInset: Bool, held: Bool, voiceOver: Bool, pinching: Bool = false) -> Bool {
        hasInset && (held || voiceOver || pinching)
    }

    /// VoiceOver's action, named for what it does next.
    static func actionName(showingWhole: Bool) -> String {
        showingWhole ? "Show both photos" : "Show whole photo"
    }
}

/// Which top corner of a post the small photo sits in. It starts top-left, where the camera
/// put it (`DualCaptureLayout`); dragged sideways it follows the finger between the two
/// corners and settles in the one its middle is heading for.
nonisolated enum PostInsetCorner: Equatable {
    case topLeading
    case topTrailing

    var opposite: PostInsetCorner {
        self == .topLeading ? .topTrailing : .topLeading
    }

    /// The small photo's frame here: `topLeft` (`DualCaptureLayout.insetRect`), or its mirror
    /// image in the top right, as far in from that edge.
    func rect(from topLeft: CGRect, in size: CGSize) -> CGRect {
        switch self {
        case .topLeading:
            return topLeft
        case .topTrailing:
            return CGRect(x: size.width - topLeft.maxX, y: topLeft.minY,
                          width: topLeft.width, height: topLeft.height)
        }
    }

    /// How far a sideways drag of `translationX` moves the small photo from this corner:
    /// with the finger, but never past the other corner nor back past this one.
    func dragOffset(_ translationX: CGFloat, from topLeft: CGRect, in size: CGSize) -> CGFloat {
        let travel = max(0, size.width - topLeft.maxX - topLeft.minX)
        switch self {
        case .topLeading:
            return min(max(translationX, 0), travel)
        case .topTrailing:
            return min(max(translationX, -travel), 0)
        }
    }

    /// Where the small photo settles once a drag ends: the corner on the side its middle is
    /// heading for, `projectedX` being the drag's predicted end, so a flick carries it across.
    func settled(projectedX: CGFloat, from topLeft: CGRect, in size: CGSize) -> PostInsetCorner {
        let middle = rect(from: topLeft, in: size).midX + projectedX
        return middle > size.width / 2 ? .topTrailing : .topLeading
    }

    /// A drag moves the small photo only when it runs more sideways than up or down;
    /// anything steeper is the feed scrolling.
    static func isSideways(_ translation: CGSize) -> Bool {
        abs(translation.width) > abs(translation.height)
    }
}

/// A drag on a post's small photo while it lasts, kept in `@GestureState`, which SwiftUI
/// clears the moment the drag ends or the system cuts it off, so the photo is never left
/// between corners.
nonisolated struct PostInsetDrag: Equatable {
    var sideways: Bool
    var offset: CGFloat = 0
    /// Reduce Motion was on: cleared, the photo goes straight back instead of springing.
    var reduceMotion: Bool

    init(firstMove translation: CGSize, reduceMotion: Bool) {
        sideways = PostInsetCorner.isSideways(translation)
        self.reduceMotion = reduceMotion
    }

    /// Cleared, the photo springs back to its corner: only after a drag that moved it, and
    /// never under Reduce Motion.
    var springsBack: Bool { sideways && !reduceMotion }

    static var settle: Animation { .spring(response: 0.35, dampingFraction: 0.78) }

    /// The transaction SwiftUI clears a drag in.
    static func reset(_ drag: PostInsetDrag?, _ transaction: inout Transaction) {
        if drag?.springsBack == true { transaction.animation = settle }
    }
}

/// How a drag on a post's small photo began: where the finger went down, which tells one drag
/// from the next, and whether its first move ran sideways.
nonisolated struct PostInsetDragStart: Equatable {
    var location: CGPoint
    var sideways: Bool
}

/// The line under "Delete photo?", saying what deleting does to this photo.
nonisolated enum PhotoDeleteCopy {
    /// `isLocal`: taken on this phone, so its copy in my night here goes too. `isPending`:
    /// still on its way, so nobody has it yet.
    static func message(isLocal: Bool, isPending: Bool) -> String {
        if isPending { return "It won't be posted, and it's removed from your night." }
        return isLocal ? "It's removed for your friends and from your night." : "It's removed for your friends."
    }
}

/// How one of my photos on its way looks next to posted ones.
nonisolated enum PendingPostLook {
    nonisolated enum Stage: Equatable {
        /// Its call is out, or about to go: blurred, "Posting…" and a spinner.
        case posting
        /// A try didn't go through, or the phone is offline: blurred, "Waiting to post" and
        /// "Retry now". Never a spinner that runs on with nothing happening.
        case waiting
        /// Posted, its answer unread, the feed's copy not here yet: clear, "Posted ✓".
        case posted
        /// Out of retries: dimmed, "Couldn't post" and Retry.
        case failed
    }

    /// A first try goes within seconds of the shot; past this, a post not yet sent says so.
    static let firstTryWindow: TimeInterval = 15

    static func stage(_ state: QueuedPost.State, attempts: Int, posted: Bool, offline: Bool,
                      takenAt: Date = .distantFuture, now: Date = Date()) -> Stage {
        if state == .failed { return .failed }
        if posted { return .posted }
        if state == .uploading { return .posting }
        let firstTryLate = now.timeIntervalSince(takenAt) > firstTryWindow
        return attempts > 0 || offline || firstTryLate ? .waiting : .posting
    }

    /// Blurred until it's out (the owner's call, 2026-12-01).
    static func photoBlur(_ stage: Stage) -> CGFloat {
        stage == .posting || stage == .waiting ? 14 : 0
    }

    /// Dimmed only once it couldn't post.
    static func photoOpacity(_ stage: Stage) -> Double {
        stage == .failed ? 0.55 : 1
    }
}

/// The slow highlight that crosses a post while it loads: a soft band from just off the left
/// edge to just off the right once every `period`, every placeholder on screen in step.
nonisolated enum SkeletonSweep {
    static let period: TimeInterval = 1.4
    /// The band's width, as a share of what it crosses.
    static let bandShare: CGFloat = 0.6
    /// The white at the band's middle: a hint of light, never a flash.
    static let highlightOpacity: Double = 0.06

    /// How far through its crossing the sweep is at `time`, from 0 up to but never 1.
    static func phase(at time: TimeInterval) -> Double {
        guard time.isFinite else { return 0 }
        let phase = time.truncatingRemainder(dividingBy: period) / period
        let wrapped = phase < 0 ? phase + 1 : phase
        return wrapped < 1 ? wrapped : 0
    }

    /// The band's width across `width`; none across nothing or a width that isn't a number.
    static func bandWidth(for width: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0 else { return 0 }
        return width * bandShare
    }

    /// The band's leading edge at `phase`: fully off the left at 0, fully off the right at 1.
    static func bandOffset(phase: Double, width: CGFloat, band: CGFloat) -> CGFloat {
        let held = min(max(phase.isFinite ? phase : 0, 0), 1)
        return -band + CGFloat(held) * (width + band)
    }
}
