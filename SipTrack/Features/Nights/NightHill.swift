import SwiftUI

/// A past night's alcohol curve as a hill, edge to edge on its card, with a dot at its top.
/// It covers what the night's Summary draws, from its start to its close. The line takes the
/// colour of the level it passes, so a calm night is a low green hill and a long one climbs
/// through amber to red, each drink a bump on the way up. A night with no alcohol is a green
/// horizon under the moon. It draws itself in.
struct NightHill: View {
    /// The curve and its highest point, in a box of one by one.
    private let points: [CGPoint]
    private let peak: (point: CGPoint, bac: Double)?
    /// The level at the top of the hill's box: the night's peak, or this for a calmer one, so
    /// calm nights stay low.
    private let top: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDrawn = false

    /// How long the line takes to run from the night's start to its close.
    private static let drawIn = Animation.easeInOut(duration: 0.9)

    /// - Parameter curve: The night's BAC; nil or empty with no drinks.
    init(curve: BACPath?) {
        let samples = curve?.samples ?? []
        let highest = NightStats.peak(samples)
        let top = max(0.08, highest?.bac ?? 0)
        func place(_ sample: BACDataPoint) -> CGPoint {
            curve?.point(at: sample.date, bac: sample.bac, in: CGSize(width: 1, height: 1), yMax: top) ?? .zero
        }
        points = highest == nil ? [CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1)] : samples.map(place)
        peak = highest.map { (place($0), $0.bac) }
        self.top = top
    }

    /// Each stage's colour at the middle of its levels, up a scale that reaches past the box.
    private var colors: LinearGradient {
        let highest = IntoxicationStage.all.last?.maxBAC ?? 1
        return LinearGradient(
            stops: IntoxicationStage.all.map { .init(color: $0.colorOnDark, location: ($0.minBAC + $0.maxBAC) / 2 / highest) },
            startPoint: .bottom, endPoint: UnitPoint(x: 0.5, y: 1 - highest / top)
        )
    }

    var body: some View {
        ZStack {
            HillShape(points: points, isClosed: true)
                .fill(colors)
                .mask(LinearGradient(colors: [DSColor.background.opacity(DSOpacity.underCurve), .clear],
                                     startPoint: .top, endPoint: .bottom))
                .opacity(isDrawn ? 1 : 0)
            HillShape(points: points)
                .trim(from: 0, to: isDrawn ? 1 : 0)
                .stroke(colors, style: StrokeStyle(lineWidth: DSSize.sparklineStroke, lineCap: .round, lineJoin: .round))
            if let peak {
                GeometryReader { box in
                    let side = DSSize.peakDot + 2 * DSSize.progressLine
                    Circle()
                        .fill(IntoxicationStage.stage(for: peak.bac).colorOnDark)
                        .strokeBorder(DSColor.surface, lineWidth: DSSize.progressLine)
                        .frame(width: side, height: side)
                        .scaleEffect(isDrawn ? 1 : 0)
                        // Whole on the card, for a night closed at its peak.
                        .position(x: min(max(side / 2, peak.point.x * box.size.width), box.size.width - side / 2),
                                  y: peak.point.y * box.size.height)
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if peak == nil {
                Image(systemName: "moon.stars.fill")
                    .dsText(.title, color: DSColor.Stage.sober)
                    .padding(DSSpacing.s)
                    .opacity(isDrawn ? 1 : 0)
            }
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : Self.drawIn) { isDrawn = true }
        }
        .accessibilityHidden(true)
    }
}

/// A line through points of a box of one by one.
private struct HillShape: Shape {
    let points: [CGPoint]
    /// Down to the bottom and closed, to be filled.
    var isClosed = false

    func path(in rect: CGRect) -> Path {
        let corners = isClosed ? [CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)] : []
        var path = Path()
        path.addLines((points + corners).map {
            CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height)
        })
        if isClosed { path.closeSubpath() }
        return path
    }
}
