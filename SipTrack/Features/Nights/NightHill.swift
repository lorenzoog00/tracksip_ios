import SwiftUI

/// A past night's alcohol curve as a hill, edge to edge on its card, with a dot at its top.
/// The line takes the colour of the level it passes, so a calm night is a low green hill and
/// a long one climbs through amber to red, each drink a bump on the way up. A night with no
/// alcohol is a green horizon under the moon. It draws itself in.
struct NightHill: View {
    private let curve: [Double]
    /// The level at the top of the hill's box: the night's peak, or this for a calmer one, so
    /// calm nights stay low.
    private let top: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDrawn = false

    /// - Parameter curve: The night's BAC at even steps; empty with no drinks.
    init(curve: [Double]) {
        self.curve = curve.count > 1 ? curve : [0, 0]
        top = max(0.08, curve.max() ?? 0)
    }

    /// Each stage's colour at the middle of its levels, up a scale that reaches past the box.
    private var colors: LinearGradient {
        let highest = IntoxicationStage.all.last?.maxBAC ?? 1
        return LinearGradient(
            stops: IntoxicationStage.all.map { .init(color: $0.color, location: ($0.minBAC + $0.maxBAC) / 2 / highest) },
            startPoint: .bottom, endPoint: UnitPoint(x: 0.5, y: 1 - highest / top)
        )
    }

    var body: some View {
        ZStack {
            HillShape(curve: curve, top: top, isClosed: true)
                .fill(colors)
                .mask(LinearGradient(colors: [DSColor.background.opacity(DSOpacity.underCurve), .clear],
                                     startPoint: .top, endPoint: .bottom))
                .opacity(isDrawn ? 1 : 0)
            HillShape(curve: curve, top: top)
                .trim(from: 0, to: isDrawn ? 1 : 0)
                .stroke(colors, style: StrokeStyle(lineWidth: DSSize.sparklineStroke, lineCap: .round, lineJoin: .round))
            GeometryReader { box in
                if let peak = curve.indices.max(by: { curve[$0] < curve[$1] }), curve[peak] > 0 {
                    Circle()
                        .fill(IntoxicationStage.stage(for: curve[peak]).color)
                        .strokeBorder(DSColor.surface, lineWidth: DSSize.progressLine)
                        .frame(width: DSSize.peakDot + 2 * DSSize.progressLine, height: DSSize.peakDot + 2 * DSSize.progressLine)
                        .scaleEffect(isDrawn ? 1 : 0)
                        .position(HillShape(curve: curve, top: top).point(peak, in: box.frame(in: .local)))
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if curve.allSatisfy({ $0 <= 0 }) {
                Image(systemName: "moon.stars.fill")
                    .dsText(.title, color: DSColor.Stage.sober)
                    .padding(DSSpacing.s)
                    .opacity(isDrawn ? 1 : 0)
            }
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.9)) { isDrawn = true }
        }
        .accessibilityHidden(true)
    }
}

private struct HillShape: Shape {
    let curve: [Double]
    let top: Double
    /// Down to the bottom and closed, to be filled.
    var isClosed = false

    func point(_ index: Int, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + rect.width * CGFloat(index) / CGFloat(max(1, curve.count - 1)),
                y: rect.maxY - rect.height * curve[index] / top)
    }

    func path(in rect: CGRect) -> Path {
        var points = curve.indices.map { point($0, in: rect) }
        if isClosed { points += [CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)] }
        var path = Path()
        path.addLines(points)
        if isClosed { path.closeSubpath() }
        return path
    }
}
