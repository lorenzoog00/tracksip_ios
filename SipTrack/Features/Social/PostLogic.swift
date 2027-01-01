import Combine
import SwiftUI

// The decisions behind a post on the Social feed, apart from the views so they are tested.

/// Small formatters shared by the feed and a friend's night.
enum FriendNightFormat {
    /// "42m" or "3h 12m".
    nonisolated static func duration(_ interval: TimeInterval) -> String {
        let minutes = wholeMinutes(interval)
        if minutes < 60 { return String(localized: "\(minutes)m") }
        return String(localized: "\(String(minutes / 60))h \(minutes % 60)m")
    }

    /// A duration for VoiceOver, which reads "1h 29m" letter by letter: "1 hour 29 minutes",
    /// "35 minutes", "2 hours".
    nonisolated static func spoken(minutes total: Int) -> String {
        let hours = total / 60
        let minutes = total % 60
        let mins = minutes == 1 ? String(localized: "1 minute") : String(localized: "\(minutes) minutes")
        guard hours > 0 else { return mins }
        let hrs = hours == 1 ? String(localized: "1 hour") : String(localized: "\(hours) hours")
        return minutes == 0 ? hrs : "\(hrs) \(mins)"
    }

    /// "just now", "12m ago", "3h ago".
    nonisolated static func ago(_ interval: TimeInterval) -> String {
        let minutes = wholeMinutes(interval)
        if minutes < 1 { return String(localized: "just now") }
        if minutes < 60 { return String(localized: "\(minutes)m ago") }
        return String(localized: "\(String(minutes / 60))h ago")
    }

    /// Whole minutes, 0 for negative or non-finite input, capped at 100 days so the Int
    /// conversion can never trap on a friend's bad data.
    nonisolated static func wholeMinutes(_ interval: TimeInterval) -> Int {
        guard interval.isFinite, interval > 0 else { return 0 }
        return Int(min(interval / 60, 144_000).rounded(.down))
    }

    /// "1 drink", "3 drinks".
    static func drinkLabel(_ count: Int) -> String {
        count == 1 ? String(localized: "1 drink") : String(localized: "\(count) drinks")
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
        let age = minutes < 1 ? String(localized: "just now") : (minutes < 60 ? String(localized: "\(minutes)m") : String(localized: "\(String(minutes / 60))h"))
        if nightIsLive { return String(localized: "● Live · \(age)") }
        return minutes < 1 ? age : String(localized: "\(age) ago")
    }

    /// The same for VoiceOver, which reads "4m" letter by letter: "live, 4 minutes ago".
    static func spokenText(takenAt: Date, nightIsLive: Bool, now: Date) -> String {
        let minutes = FriendNightFormat.wholeMinutes(now.timeIntervalSince(takenAt))
        let age: String
        if minutes < 1 {
            age = String(localized: "just now")
        } else if minutes < 60 {
            age = minutes == 1 ? String(localized: "1 minute ago") : String(localized: "\(minutes) minutes ago")
        } else {
            let hours = minutes / 60
            age = hours == 1 ? String(localized: "1 hour ago") : String(localized: "\(hours) hours ago")
        }
        return nightIsLive ? String(localized: "live, \(age)") : age
    }
}

/// A double tap on a photo: 🍻, with a haptic, a pulse on its pill and a big 🍻 that pops on
/// the photo and fades (the owner's call, 2026-11-30).
nonisolated enum PhotoDoubleTap {
    static let reaction: Reaction = .beer
    /// The VoiceOver action that does the same.
    static let actionName = String(localized: "React")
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
        case .beer: String(localized: "Cheers")
        case .water: String(localized: "Water")
        }
    }
}

/// A post's photo as two fingers grow and move it, inside its frame like BeReal's: what is under
/// the fingers stays under them, and the photo always fills the frame. Let go of, it goes back
/// (`PhotoZoom()`). No double-tap zoom: a double tap reacts.
nonisolated struct PhotoZoom: Equatable {
    /// How far the fingers have spread since they came down, past what the photo follows:
    /// closed too far, they open that much again before it grows.
    var spread: CGFloat = 1
    /// The photo's top-left corner, from the frame's.
    var offset = CGSize.zero

    var scale: CGFloat { min(max(spread, 1), Self.maxScale) }
    static let maxScale: CGFloat = 4
    /// Back to its place. A spring would keep the fingers' speed and leave the frame's edge.
    static let back = Animation.timingCurve(backCurve, duration: backSeconds)
    private static let backCurve = UnitCurve.easeOut
    static let backSeconds = 0.35

    /// Where the photo is, `seconds` after it was let go of here: a new pinch takes it from there.
    func back(after seconds: TimeInterval) -> PhotoZoom {
        let left = 1 - Self.backCurve.value(at: min(max(seconds / Self.backSeconds, 0), 1))
        return PhotoZoom(spread: 1 + (scale - 1) * left, offset: CGSize(width: offset.width * left, height: offset.height * left))
    }

    /// The card whose photo holds the feed still, once `card` is pinched or let go of: another
    /// card letting go doesn't free it.
    static func holder(_ holder: String?, card: String, pinched: Bool) -> String? {
        pinched ? card : holder == card ? nil : holder
    }

    /// The fingers' middle went from `start` to `now`, and they are `factor` times further apart.
    func moved(by factor: CGFloat, from start: CGPoint, to now: CGPoint, in size: CGSize) -> PhotoZoom {
        var zoom = PhotoZoom(spread: spread * factor)
        let growth = zoom.scale / scale
        func corner(_ start: CGFloat, _ now: CGFloat, _ offset: CGFloat, _ side: CGFloat) -> CGFloat {
            min(0, max(side * (1 - zoom.scale), now - (start - offset) * growth))
        }
        zoom.offset = CGSize(width: corner(start.x, now.x, offset.width, size.width),
                             height: corner(start.y, now.y, offset.height, size.height))
        return zoom
    }
}

/// Holding a post's big photo shows it whole: the small photo fades out once the finger has
/// been down `minimumPress`, and comes back the moment it lifts. VoiceOver's action does the
/// same until the photo loses focus. Each viewer's own.
nonisolated enum PostWholePhoto {
    static let minimumPress: Duration = .milliseconds(250)
    /// The small photo's fade out and back.
    static let fade: TimeInterval = 0.15

    /// `minimumPress` in seconds, for an animation's delay.
    static var minimumPressSeconds: TimeInterval { minimumPress / Duration.seconds(1) }

    /// Whether the small photo is out of sight: the big one held or pinched, or VoiceOver
    /// showing it whole. Never on a post without a small photo.
    static func hidesInset(hasInset: Bool, held: Bool, voiceOver: Bool, pinching: Bool = false) -> Bool {
        hasInset && (held || voiceOver || pinching)
    }

    /// VoiceOver's action, named for what it does next.
    static func actionName(showingWhole: Bool) -> String {
        showingWhole ? String(localized: "Show both photos") : String(localized: "Show whole photo")
    }
}

/// Which corner of a post the small photo sits in, like BeReal. It starts top-left, where the
/// camera put it (`DualCaptureLayout`); dragged, it follows the finger anywhere on the big
/// photo and settles in the corner nearest where it is heading.
nonisolated enum PostInsetCorner: Equatable {
    case topLeading, topTrailing, bottomTrailing, bottomLeading

    /// The next corner round, clockwise: VoiceOver's "Move small photo".
    var next: PostInsetCorner {
        switch self {
        case .topLeading: .topTrailing
        case .topTrailing: .bottomTrailing
        case .bottomTrailing: .bottomLeading
        case .bottomLeading: .topLeading
        }
    }

    /// Where it is, for VoiceOver.
    var spokenName: String {
        switch self {
        case .topLeading: String(localized: "top left")
        case .topTrailing: String(localized: "top right")
        case .bottomTrailing: String(localized: "bottom right")
        case .bottomLeading: String(localized: "bottom left")
        }
    }

    private var isTrailing: Bool { self == .topTrailing || self == .bottomTrailing }
    private var isBottom: Bool { self == .bottomLeading || self == .bottomTrailing }

    /// The small photo's frame here: `topLeft` (`DualCaptureLayout.insetRect`), or its mirror
    /// image in another corner, as far in from those edges.
    func rect(from topLeft: CGRect, in size: CGSize) -> CGRect {
        CGRect(x: isTrailing ? size.width - topLeft.maxX : topLeft.minX,
               y: isBottom ? size.height - topLeft.maxY : topLeft.minY,
               width: topLeft.width, height: topLeft.height)
    }

    /// How far a drag of `translation` moves the small photo from this corner: with the
    /// finger, but never out of the margins the corners keep.
    func dragOffset(_ translation: CGSize, from topLeft: CGRect, in size: CGSize) -> CGSize {
        let start = rect(from: topLeft, in: size)
        let x = min(max(start.minX + translation.width, topLeft.minX), size.width - topLeft.maxX)
        let y = min(max(start.minY + translation.height, topLeft.minY), size.height - topLeft.maxY)
        return CGSize(width: x - start.minX, height: y - start.minY)
    }

    /// Where the small photo settles once a drag ends: the corner of the quarter its middle
    /// is heading for, `projected` being the drag's predicted end, so a flick carries it.
    func settled(projected: CGSize, from topLeft: CGRect, in size: CGSize) -> PostInsetCorner {
        let start = rect(from: topLeft, in: size)
        let right = start.midX + projected.width > size.width / 2
        let bottom = start.midY + projected.height > size.height / 2
        switch (right, bottom) {
        case (false, false): return .topLeading
        case (true, false): return .topTrailing
        case (true, true): return .bottomTrailing
        case (false, true): return .bottomLeading
        }
    }
}

/// A drag on a post's small photo while it lasts, kept in `@GestureState`, which SwiftUI
/// clears the moment the drag ends or the system cuts it off, so the photo is never left
/// between corners.
nonisolated struct PostInsetDrag: Equatable {
    var offset: CGSize = .zero
    /// Reduce Motion was on: cleared, the photo goes straight back instead of springing.
    var reduceMotion: Bool

    static var settle: Animation { .spring(response: 0.35, dampingFraction: 0.78) }

    /// The transaction SwiftUI clears a drag in.
    static func reset(_ drag: PostInsetDrag?, _ transaction: inout Transaction) {
        if drag?.reduceMotion == false { transaction.animation = settle }
    }
}

/// The line under "Delete photo?", saying what deleting does to this photo.
nonisolated enum PhotoDeleteCopy {
    /// `isLocal`: taken on this phone, so its copy in my night here goes too. `isPending`:
    /// still on its way, so nobody has it yet.
    static func message(isLocal: Bool, isPending: Bool) -> String {
        if isPending { return String(localized: "It won't be posted, and it's removed from your night.") }
        return isLocal ? String(localized: "It's removed for your friends and from your night.") : String(localized: "It's removed for your friends.")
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
