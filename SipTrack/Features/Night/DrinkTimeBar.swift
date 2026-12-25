import SwiftUI

/// A bar that fills over the time of the night's latest drink, with a turtle walking along
/// it: go slow. Its time up, the turtle sleeps in its shell until the next drink sends it
/// back to the start.
struct DrinkTimeBar: View {
    let title: String
    let time: DrinkTime
    let isOnScreen: Bool

    private static let barHeight: CGFloat = 9
    /// The turtle's walks: in to its place, back to the start for a new drink, and on with the clock.
    private static let walkIn: Animation = .easeOut(duration: 0.7)
    private static let walkBack: Animation = .easeInOut(duration: 1.2)
    private static let walkOn: Animation = .linear(duration: 1)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The share on screen. 0 at first, so the turtle walks in to its place.
    @State private var shown = 0.0
    @State private var walksBack = false

    private var isAsleep: Bool { shown >= 1 }

    var body: some View {
        VStack(spacing: DSSpacing.xs) {
            bar
            HStack(spacing: DSSpacing.s) {
                Text(title)
                    .dsText(.body, color: DSColor.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(DrinkTime.word(shown))
                    .dsText(.body, weight: .semibold, color: DSColor.accent)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, DSSpacing.m)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(DrinkTime.word(shown))
        .task(id: time) { await follow() }
    }

    private var bar: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let half = DrinkTurtle.size.width / 2
            // The middle of the turtle, which stays within the bar's ends.
            let middle = half + max(0, width - 2 * half) * CGFloat(shown)
            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(DSColor.textPrimary.opacity(0.12))
                    .frame(width: width, height: Self.barHeight)
                    .offset(y: DrinkTurtle.size.height - 1)
                Capsule()
                    .fill(DSColor.accent)
                    .frame(width: isAsleep ? width : middle, height: Self.barHeight)
                    .offset(y: DrinkTurtle.size.height - 1)
                DrinkTurtle(isAsleep: isAsleep, isMoving: isOnScreen && !reduceMotion)
                    .scaleEffect(x: walksBack ? -1 : 1)
                    .offset(x: middle - half)
            }
        }
        .frame(height: DrinkTurtle.size.height + DSSpacing.xs)
    }

    /// Takes the turtle to where the drink is and keeps it there.
    private func follow() async {
        walksBack = false
        let now = time.share(at: Date())
        if reduceMotion {
            shown = now
        } else if now < shown - 0.02 {
            walksBack = true
            withAnimation(Self.walkBack) { shown = now } completion: { walksBack = false }
        } else {
            withAnimation(Self.walkIn) { shown = now }
        }
        guard now < 1 else { return }
        for await share in time.shares() {
            withAnimation(reduceMotion ? nil : Self.walkOn) { shown = share }
        }
    }
}

/// The turtle, seen from its right side: a drawing in points, which keeps its size whatever
/// the text size.
private struct DrinkTurtle: View {
    let isAsleep: Bool
    let isMoving: Bool

    static let size = CGSize(width: 36, height: 30)
    /// Into the shell and out of it.
    private static let tuck: Animation = .spring(response: 0.5, dampingFraction: 0.7)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !isMoving)) { context in
            let clock = isMoving ? context.date.timeIntervalSinceReferenceDate : 0
            let step = isAsleep ? 0 : sin(clock * 5)
            ZStack {
                Group {
                    leg(x: 10.5, swing: step)
                    leg(x: 22.5, swing: -step)
                }
                .offset(y: isAsleep ? -5 : 0)
                head
                    .offset(y: CGFloat(step) * 0.7)
                    .offset(x: isAsleep ? -12 : 0, y: isAsleep ? 2 : 0)
                shell
                    .rotationEffect(.degrees(step * 1.5))
                    // Breathing.
                    .scaleEffect(y: isAsleep ? 1 + 0.04 * sin(clock * 1.6) : 1, anchor: .bottom)
                if isAsleep {
                    snore(clock: clock)
                        .transition(.opacity)
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
        }
        .animation(isMoving ? Self.tuck : nil, value: isAsleep)
        .dynamicTypeSize(.large)
        .accessibilityHidden(true)
    }

    private func leg(x: CGFloat, swing: Double) -> some View {
        Capsule()
            .fill(DSColor.Turtle.skin)
            .frame(width: 5, height: 7)
            .rotationEffect(.degrees(swing * 16), anchor: .top)
            .position(x: x, y: 26)
    }

    private var head: some View {
        ZStack {
            Capsule()
                .fill(DSColor.Turtle.skin)
                .frame(width: 11, height: 5)
                .rotationEffect(.degrees(-25))
                .position(x: 27.5, y: 22)
            Circle()
                .fill(DSColor.Turtle.skin)
                .frame(width: 8, height: 8)
                .position(x: 31, y: 19)
            Circle()
                .fill(DSColor.background)
                .frame(width: 2, height: 2)
                .position(x: 32.5, y: 18)
        }
    }

    private var shell: some View {
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: 5, y: 25))
                path.addCurve(to: CGPoint(x: 28, y: 25),
                              control1: CGPoint(x: 5, y: 9), control2: CGPoint(x: 28, y: 9))
                path.closeSubpath()
            }
            .fill(DSColor.success)
            Path { path in
                path.move(to: CGPoint(x: 11, y: 22))
                path.addLine(to: CGPoint(x: 15, y: 17))
                path.addLine(to: CGPoint(x: 18, y: 17))
                path.addLine(to: CGPoint(x: 22, y: 22))
            }
            .stroke(DSColor.Turtle.shellLines, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
            Capsule()
                .fill(DSColor.Turtle.skin)
                .frame(width: 25, height: 4)
                .position(x: 16.5, y: 25.5)
        }
    }

    /// Two z's, the second larger and higher, breathing with the shell.
    private func snore(clock: Double) -> some View {
        ZStack {
            Text("z")
                .dsNumber(.footnote, weight: .semibold)
                .scaleEffect(0.7)
                .opacity(0.65 + 0.35 * sin(clock * 1.6))
                .position(x: 27, y: 10)
            Text("z")
                .dsNumber(.footnote, weight: .semibold)
                .scaleEffect(0.85)
                .opacity(0.65 + 0.35 * sin(clock * 1.6 - 1))
                .position(x: 33, y: 4)
        }
        .foregroundStyle(DSColor.textSecondary)
    }
}
