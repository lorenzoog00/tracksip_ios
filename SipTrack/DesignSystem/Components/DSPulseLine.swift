import SwiftUI

/// A heartbeat trace drawn left to right over and over, for a wait the app can't measure,
/// such as the morning plan being written. It draws only and is hidden from VoiceOver: the
/// words beside it say what is happening. With Reduce Motion it holds still, fully drawn.
struct DSPulseLine: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One sweep across, in seconds.
    private static let sweep = 2.2

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let elapsed = timeline.date.timeIntervalSinceReferenceDate / Self.sweep
                let progress = reduceMotion ? 1 : elapsed.truncatingRemainder(dividingBy: 1)
                draw(in: &context, size: size, upTo: progress * size.width)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, upTo scanX: CGFloat) {
        let midY = size.height / 2
        var ahead = Path()
        ahead.move(to: CGPoint(x: scanX, y: midY))
        ahead.addLine(to: CGPoint(x: size.width, y: midY))
        context.stroke(ahead, with: .color(DSColor.separator), lineWidth: DSSize.hairline)
        guard scanX > 0 else { return }

        var trace = Path()
        for x in stride(from: 0, through: scanX, by: 2) {
            let point = CGPoint(x: x, y: Self.height(at: x / size.width, midY: midY, span: size.height))
            if x == 0 { trace.move(to: point) } else { trace.addLine(to: point) }
        }
        let fade = Gradient(colors: [color.opacity(0.05), color.opacity(0.9)])
        context.stroke(trace, with: .linearGradient(fade, startPoint: .zero, endPoint: CGPoint(x: scanX, y: midY)),
                       lineWidth: 2)
        let dotY = Self.height(at: scanX / size.width, midY: midY, span: size.height)
        context.fill(Path(ellipseIn: CGRect(x: scanX - 5, y: dotY - 5, width: 10, height: 10)),
                     with: .color(color.opacity(0.25)))
        context.fill(Path(ellipseIn: CGRect(x: scanX - 3, y: dotY - 3, width: 6, height: 6)), with: .color(color))
    }

    /// The trace's height at `position` (0 to 1 across): flat, a small bump, the spike and its
    /// dip, then a wider bump, as an ECG's P wave, QRS and T wave.
    private static func height(at position: CGFloat, midY: CGFloat, span: CGFloat) -> CGFloat {
        let s = position.truncatingRemainder(dividingBy: 1)
        switch s {
        case 0.08..<0.14: return midY - span * 0.13 * sin((s - 0.08) / 0.06 * .pi)
        case 0.26..<0.30: return midY + span * 0.09 * ((s - 0.26) / 0.04)
        case 0.30..<0.34: return midY - span * 0.44 * sin((s - 0.30) / 0.04 * .pi)
        case 0.34..<0.38: return midY + span * 0.20 * sin((s - 0.34) / 0.04 * .pi)
        case 0.48..<0.62: return midY - span * 0.16 * sin((s - 0.48) / 0.14 * .pi)
        default: return midY
        }
    }
}
