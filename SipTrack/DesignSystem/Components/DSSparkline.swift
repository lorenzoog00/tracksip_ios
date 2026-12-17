import Charts
import SwiftUI

/// A small line of how one number moved over a stretch of time, with no axes and no
/// labels: a night's alcohol level under its peak. Marks along the bottom show when
/// something happened, such as each drink.
///
/// It draws only. Put it in a `Button` to open the full chart, and give that button the
/// words VoiceOver reads: the sparkline itself is hidden from it.
struct DSSparkline: View {
    /// One reading of the line.
    struct Point: Identifiable {
        let id: Int
        let date: Date
        let value: Double
    }

    private let points: [Point]
    private let marks: [Date]
    private let domain: ClosedRange<Date>
    private let top: Double
    private let tone: DSStatTone

    /// - Parameters:
    ///   - values: The readings, in time order.
    ///   - marks: Moments to mark along the bottom.
    ///   - start: Where the line starts; `end` where it ends. Readings outside are cut.
    ///   - tone: What the number is about, which colours the line.
    init(values: [(date: Date, value: Double)], marks: [Date] = [], from start: Date, to end: Date,
         tone: DSStatTone = .alcohol) {
        let domain = start...max(start.addingTimeInterval(60), end)
        // Charts draws past its scale's ends, so readings outside the stretch are left out.
        let shown = values.filter { domain.contains($0.date) }
        self.points = shown.enumerated().map { Point(id: $0.offset, date: $0.element.date, value: $0.element.value) }
        self.marks = marks.filter { domain.contains($0) }
        self.domain = domain
        self.top = DSSparklineScale.top(for: shown.map { $0.value })
        self.tone = tone
    }

    var body: some View {
        Chart {
            RuleMark(y: .value("Baseline", 0.0))
                .foregroundStyle(DSColor.separator)
                .lineStyle(StrokeStyle(lineWidth: DSSize.hairline))
            ForEach(points) { point in
                LineMark(x: .value("Time", point.date), y: .value("Value", point.value))
                    .foregroundStyle(tone.color)
                    .lineStyle(StrokeStyle(lineWidth: DSSize.sparklineStroke, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            ForEach(Array(marks.enumerated()), id: \.offset) { mark in
                PointMark(x: .value("Time", mark.element), y: .value("Value", 0.0))
                    .foregroundStyle(DSColor.textSecondary)
                    .symbolSize(CGSize(width: DSSize.sparklineMark, height: DSSize.sparklineMark))
            }
        }
        .chartXScale(domain: domain)
        // Room under zero, so the marks on the baseline are drawn whole.
        .chartYScale(domain: DSSparklineScale.bottom(for: top)...top)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartPlotStyle { $0.clipped() }
        .frame(height: DSSize.sparkline)
        .accessibilityHidden(true)
    }
}

/// Where the top of a sparkline sits: a little over its highest reading, so the peak is
/// never drawn against the edge, and above zero when every reading is zero.
nonisolated enum DSSparklineScale {
    static func top(for values: [Double]) -> Double {
        let highest = values.filter(\.isFinite).max() ?? 0
        return highest > 0 ? highest * 1.1 : 1
    }

    /// Where the bottom sits: under zero by a mark's share of the line's height.
    static func bottom(for top: Double) -> Double {
        -top * Double(DSSize.sparklineMark / DSSize.sparkline)
    }
}
