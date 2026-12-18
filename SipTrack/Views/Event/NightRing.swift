import SwiftUI

// MARK: - The night ring

/// How drunk, at a glance: a ring of seven segments, one a stage, filled clockwise from
/// 12 o'clock in the colour of the stage you are at, with the BAC inside. The stages ahead
/// stay grey, so nothing reads as something to unlock. It never says anyone may drive.
struct NightRing: View {
    let bac: Double
    /// The driving limit, a white tick across the ring; nil outside driving mode.
    let limit: Double?
    /// How many drinks are logged: a change pulses the ring. BAC itself rises as the drink
    /// is absorbed, so the tap would otherwise show nothing at first.
    let pours: Int
    /// When the night started, for "4 drinks · 1h 29m out".
    let start: Date
    /// The ring's diameter at the default text sizes.
    let size: CGFloat
    /// False while another tab covers this screen, so the ring keeps still.
    let isOnScreen: Bool

    /// Where the ring is, for the one that drains when the night ends to start from
    /// (`NightOverView`); nil with no night screen up.
    static var frameOnScreen: CGRect?

    /// The ring at the accessibility text sizes: no bigger, so the screen still holds it.
    static let accessibilityDiameter: CGFloat = 262

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showLearnView = false

    private var stage: IntoxicationStage { IntoxicationStage.stage(for: bac) }
    private var diameter: CGFloat { dynamicTypeSize.isAccessibilitySize ? Self.accessibilityDiameter : size }
    private var line: CGFloat { BACRing.Size.night(diameter).lineWidth }
    /// The pulse and the halo, when a drink is logged on screen and motion is on.
    private var moves: Bool { isOnScreen && !reduceMotion }

    var body: some View {
        VStack(spacing: DSSpacing.s) {
            ring
            stagePill
            pourLine
        }
        .frame(maxWidth: .infinity)
        .background { glow }
        .overlay(alignment: .topTrailing) { infoButton }
        .sheet(isPresented: $showLearnView) {
            NavigationStack {
                LearnScreen()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showLearnView = false }
                        }
                    }
            }
        }
    }

    // MARK: The ring

    private var ring: some View {
        // Copied out for the pulse's closures.
        let haloColor = stage.color
        let haloWidth = line + 22
        let moving = self.moves
        let spring = Self.pulseSpring
        return BACRing(bac: bac, limit: limit, size: .night(diameter))
            .keyframeAnimator(initialValue: NightRingPulse(), trigger: pours) { content, pulse in
                content
                    .scaleEffect(pulse.scale)
                    .background {
                        Circle()
                            .stroke(haloColor, lineWidth: haloWidth)
                            .blur(radius: 10)
                            .opacity(pulse.halo)
                    }
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    SpringKeyframe(moving ? 1.06 : 1, duration: 0.15, spring: spring)
                    SpringKeyframe(1, duration: 0.5, spring: spring)
                }
                KeyframeTrack(\.halo) {
                    LinearKeyframe(moving ? 0.45 : 0, duration: 0.15, timingCurve: .easeOut)
                    LinearKeyframe(0, duration: 0.75, timingCurve: .easeOut)
                }
            }
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { Self.frameOnScreen = $0 }
            .onDisappear { Self.frameOnScreen = nil }
    }

    private static let pulseSpring = Spring(response: 0.35, dampingRatio: 0.55)

    // MARK: Under the ring

    private var stagePill: some View {
        Text(stage.name)
            .dsText(.footnote, weight: .bold, color: stage.onColor)
            .contentTransition(.opacity)
            .padding(.horizontal, DSSpacing.s)
            .padding(.vertical, DSSpacing.xxs)
            .background(stage.color, in: Capsule())
            .animation(.easeInOut(duration: 0.6), value: stage.name)
            .accessibilityHidden(true)
    }

    private var pourLine: some View {
        TimelineView(.everyMinute) { context in
            Text("\(pours == 1 ? "1 drink" : "\(pours) drinks") · \(LiveNightPillText.elapsed(since: start, now: context.date)) out")
                .dsText(.footnote, color: DSColor.textSecondary)
                .multilineTextAlignment(.center)
                .monospacedDigit()
        }
    }

    /// The stage's colour, soft behind the ring; stronger at Danger.
    private var glow: some View {
        RadialGradient(
            colors: [stage.color.opacity(stage.name == "Danger" ? 0.5 : 0.32), stage.color.opacity(0)],
            center: .center, startRadius: 0, endRadius: diameter * 0.75
        )
        .animation(.easeInOut(duration: 0.6), value: stage.name)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var infoButton: some View {
        Button { showLearnView = true } label: {
            Image(systemName: "info.circle.fill")
                .dsText(.title, weight: .regular, color: DSColor.textSecondary)
                .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("What the levels mean")
    }
}

// MARK: - The ring itself

/// The seven-segment ring with the BAC inside, at any size: the night screen's hero
/// (`NightRing`) and Social's photo stamp (`.stamp`). Filled clockwise
/// from 12 o'clock in the current stage's colour; the stages ahead stay grey.
struct BACRing: View {
    let bac: Double
    /// The driving limit, a white tick across the ring.
    var limit: Double? = nil
    let size: Size

    struct Size {
        let diameter: CGFloat
        let lineWidth: CGFloat
        let numberSize: CGFloat
        /// "BAC" under the number; only where there is room.
        let showsLabel: Bool
        /// A black 55% disc behind the ring, so it reads over a photo.
        let onDisc: Bool

        /// The night screen: 16 pt stroke, 20 from the accessibility size (262 pt); the number
        /// 0.31 of the diameter.
        static func night(_ diameter: CGFloat) -> Size {
            Size(diameter: diameter, lineWidth: diameter >= NightRing.accessibilityDiameter ? 20 : 16,
                 numberSize: diameter * 0.31, showsLabel: true, onDisc: false)
        }

        /// The stamp on a photo post: 78 pt, a 7 pt stroke and a 21 pt number, on a dark disc.
        static let stamp = Size(diameter: 78, lineWidth: 7, numberSize: 21, showsLabel: false, onDisc: true)
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stage: IntoxicationStage { IntoxicationStage.stage(for: bac) }
    private var fill: Double { IntoxicationStage.ringFill(for: bac) }
    private var line: CGFloat { size.lineWidth }

    var body: some View {
        ZStack {
            if size.onDisc {
                Circle().fill(DSColor.background.opacity(0.55))
            }

            NightRingArcs(fill: 1, lineWidth: line)
                .stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
                .foregroundStyle(DSColor.textPrimary.opacity(0.11))

            NightRingArcs(fill: fill, lineWidth: line)
                .stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
                .animation(levelAnimation, value: fill)
                .foregroundStyle(stage.color)
                // A new stage fades in; no haptic: crossing a stage is not an achievement.
                .animation(.easeInOut(duration: 0.6), value: stage.name)

            if let limit {
                NightRingTick(fill: IntoxicationStage.ringFill(for: limit), lineWidth: line)
                    .stroke(DSColor.textPrimary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }

            number
        }
        .frame(width: size.diameter, height: size.diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Blood alcohol \(BACText.friendly(bac)) percent, \(stage.name)")
        .accessibilityValue(limit.map { "Driving limit \(String(format: "%.2f", $0)) percent" } ?? "")
    }

    private var levelAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.3) : .spring(response: 0.9, dampingFraction: 0.65)
    }

    private var number: some View {
        VStack(spacing: 0) {
            Text(BACText.friendly(bac))
                .font(.system(size: size.numberSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: bac))
                .animation(.snappy, value: bac)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if size.showsLabel {
                Text("BAC")
                    .dsText(.footnote, weight: .semibold, color: DSColor.textSecondary)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }
        .foregroundStyle(DSColor.textPrimary)
        .frame(width: max(0, size.diameter - 2 * line - DSSpacing.xs))
    }
}

/// The ring's pour pulse: its scale, and the halo's opacity.
private nonisolated struct NightRingPulse {
    var scale: CGFloat = 1
    var halo: Double = 0
}

// MARK: - Geometry

/// The seven segments of the night ring, and where a fill lands on them.
nonisolated enum NightRingSegments {
    /// One segment a stage, Sober to Danger (`IntoxicationStage.all`).
    static let count = 7

    /// How much of `segment` a ring filled to `fill` colours, 0...1.
    static func filled(_ fill: Double, segment: Int) -> Double {
        min(1, max(0, fill * Double(count) - Double(segment)))
    }

    /// Half the gap between two segments, as a share of the circle: 2.4° and the round cap,
    /// so about 5° stays open between the caps.
    static func halfGap(lineWidth: CGFloat, radius: CGFloat) -> Double {
        guard radius > 0 else { return 0 }
        let cap = Double(lineWidth / 2 / radius) * 180 / .pi
        return (2.4 + cap) / 360
    }

    /// Where a ring filled to `fill` ends, as a share of the circle clockwise from 12 o'clock.
    static func position(of fill: Double, halfGap: Double) -> Double {
        let clamped = min(1, max(0, fill))
        let index = min(count - 1, Int(clamped * Double(count)))
        let within = clamped * Double(count) - Double(index)
        let span = 1 / Double(count) - 2 * halfGap
        return Double(index) / Double(count) + halfGap + span * within
    }

    /// A share of the circle as an angle, 12 o'clock at zero, clockwise on screen.
    static func angle(_ share: Double) -> Angle {
        .radians(-Double.pi / 2 + 2 * Double.pi * share)
    }
}

/// The ring's segments filled to `fill`, as arcs to stroke with round caps.
struct NightRingArcs: Shape {
    var fill: Double
    var lineWidth: CGFloat

    var animatableData: Double {
        get { fill }
        set { fill = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = (min(rect.width, rect.height) - lineWidth) / 2
        guard radius > 0 else { return path }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let gap = NightRingSegments.halfGap(lineWidth: lineWidth, radius: radius)
        let span = 1 / Double(NightRingSegments.count) - 2 * gap
        for segment in 0..<NightRingSegments.count {
            let amount = NightRingSegments.filled(fill, segment: segment)
            guard amount > 0.000_1 else { continue }
            let start = Double(segment) / Double(NightRingSegments.count) + gap
            let from = NightRingSegments.angle(start)
            path.move(to: CGPoint(x: center.x + radius * CGFloat(cos(from.radians)),
                                  y: center.y + radius * CGFloat(sin(from.radians))))
            path.addArc(center: center, radius: radius, startAngle: from,
                        endAngle: NightRingSegments.angle(start + span * amount), clockwise: false)
        }
        return path
    }
}

/// The driving limit: a tick across the ring where `fill` lands, 7 pt past the stroke on
/// both sides.
struct NightRingTick: Shape {
    var fill: Double
    var lineWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = (min(rect.width, rect.height) - lineWidth) / 2
        guard radius > 0 else { return path }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let gap = NightRingSegments.halfGap(lineWidth: lineWidth, radius: radius)
        let angle = NightRingSegments.angle(NightRingSegments.position(of: fill, halfGap: gap)).radians
        let reach = lineWidth / 2 + 7
        func point(_ distance: CGFloat) -> CGPoint {
            CGPoint(x: center.x + distance * CGFloat(cos(angle)), y: center.y + distance * CGFloat(sin(angle)))
        }
        path.move(to: point(radius - reach))
        path.addLine(to: point(radius + reach))
        return path
    }
}
