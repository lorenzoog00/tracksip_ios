import Charts
import SwiftUI
import UIKit

/// The night's full chart in a card: the curve so far and the projection, touched to read the
/// level and the drinks of any hour, and turned full screen. The night screen's sheets, the
/// Summary, a friend's night and the Social hub all draw it.
struct NightBACChartCard: View {
    let data: NightBACChartData
    var externalSelection: Binding<Date?>? = nil
    var relatedTime: Date? = nil
    /// Off where the screen around it already says "BAC timeline", as the chart sheet's title.
    var showsTitle = true
    @State private var localSelection: Date?
    @State private var isExpanded = false
    /// The scene the full-screen chart turned, while it is up.
    @State private var chartScene: UIWindowScene?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The plot's least height full screen, and the widest the hourly log gets beside it.
    private static let wideMinHeight: CGFloat = 110
    private static let hourlyLogMaxWidth: CGFloat = 280

    private var selection: Binding<Date?> { externalSelection ?? $localSelection }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            if showsTitle {
                Label("BAC timeline", systemImage: "waveform.path.ecg")
                    .dsText(.headline, color: DSColor.textPrimary)
            }
            NightBACPlot(data: data, selection: selection, relatedTime: relatedTime)
                .frame(height: DSSize.chart)
            chartLegend
            NightBACSelection(data: data, selection: selection.wrappedValue)
            NightBACChartRow(typeSize) {
                Text("Tap or drag to explore")
                    .dsText(.footnote, color: DSColor.textSecondary)
            } trailing: {
                Button(action: expand) {
                    Label("View Chart", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.dsPill)
            }
        }
        .dsCard()
        .fullScreenCover(isPresented: $isExpanded, onDismiss: restoreOrientation) {
            expandedChart
                .statusBarHidden()
                .onAppear {
                    chartScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
                }
        }
        // Gone with the chart up (its sheet closed under it, the night ended, signed out):
        // the cover's onDismiss may never run, and the app would be left free to turn.
        .onDisappear {
            if chartScene != nil { restoreOrientation() }
        }
    }

    private func expand() {
        chartScene = PresentationAnchor.root()?.view.window?.windowScene
        // The rest of the app is portrait only; the chart may turn while it is up.
        AppOrientation.allow([.portrait, .landscape], in: chartScene)
        isExpanded = true
    }

    private func restoreOrientation() {
        AppOrientation.allow(.portrait, in: chartScene)
        chartScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        chartScene = nil
    }

    private var expandedChart: some View {
        GeometryReader { geometry in
            let size = geometry.size
            if size.height > size.width {
                // The scene can refuse landscape in a constrained window.
                wideChart(width: size.height)
                    .frame(width: size.height, height: size.width)
                    .rotationEffect(.degrees(90))
                    .frame(width: size.width, height: size.height)
            } else {
                wideChart(width: size.width)
            }
        }
        .background(DSColor.background.ignoresSafeArea())
    }

    private func wideChart(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack {
                Text("BAC timeline").dsText(.headline)
                Spacer()
                Button("Done") { isExpanded = false }
                    .dsText(.headline)
                    .frame(minHeight: DSSize.touchTarget)
            }
            HStack(alignment: .top, spacing: DSSpacing.s) {
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    NightBACPlot(data: data, selection: selection, relatedTime: relatedTime)
                        .frame(minHeight: Self.wideMinHeight, maxHeight: .infinity)
                    chartLegend
                    NightBACSelection(data: data, selection: selection.wrappedValue)
                }
                .frame(maxWidth: .infinity)
                hourlyLog
                    .frame(width: min(width * 0.32, Self.hourlyLogMaxWidth))
            }
        }
        .padding(.horizontal, DSSpacing.s)
        .padding(.bottom, DSSpacing.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(DSColor.textPrimary)
    }

    private var chartLegend: some View {
        NightBACChartRow(typeSize) {
            HStack(spacing: DSSpacing.s) {
                Label("Estimated BAC", systemImage: "line.diagonal")
                    .foregroundStyle(DSColor.accent)
                if !typeSize.isAccessibilitySize { projectionLabel }
            }
        } trailing: {
            if typeSize.isAccessibilitySize { projectionLabel }
        }
        .dsText(.footnote)
    }

    private var projectionLabel: some View {
        Label(data.isFinished ? "After close" : "Projection", systemImage: "ellipsis")
            .foregroundStyle(DSColor.water)
    }

    private var hourlyLog: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text("Drinks by hour")
                .dsText(.body, weight: .semibold)
                .accessibilityAddTraits(.isHeader)
            if data.hours.isEmpty {
                Text("No drinks logged yet.")
                    .dsText(.footnote, color: DSColor.textSecondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                        ForEach(data.hours) { hour in
                            hourButton(hour)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func hourButton(_ hour: NightBACChartData.Hour) -> some View {
        let isSelected = data.hour(containing: selection.wrappedValue ?? data.current.date)?.id == hour.id
        return Button { selection.wrappedValue = hour.firstDrinkTime } label: {
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(NightReview.time(hour.start))
                    .dsText(.body, weight: .semibold)
                Text(hour.summary)
                    .dsText(.footnote, color: DSColor.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DSSpacing.xs)
            .background(isSelected ? DSColor.surfaceRaised : DSColor.surface,
                        in: RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct NightBACPlot: View {
    let data: NightBACChartData
    @Binding var selection: Date?
    let relatedTime: Date?

    var body: some View {
        let time = selection.map { min(max($0, data.start), data.end) } ?? data.current.date
        let related = relatedTime.flatMap { (data.start...data.end).contains($0) && $0 != time ? $0 : nil }
        Chart {
            if let related {
                RectangleMark(
                    xStart: .value("Range start", min(time, related)),
                    xEnd: .value("Range end", max(time, related)),
                    yStart: .value("Baseline", 0.0), yEnd: .value("Chart height", data.yMax)
                )
                .foregroundStyle(DSColor.accent.opacity(0.09))
            }
            ForEach(data.history, id: \.date) { point in
                AreaMark(x: .value("Time", point.date), y: .value("BAC", point.bac))
                    .foregroundStyle(DSColor.accent.opacity(0.12))
                LineMark(
                    x: .value("Time", point.date), y: .value("BAC", point.bac),
                    series: .value("Series", "Estimated BAC")
                )
                .foregroundStyle(DSColor.accent)
                .lineStyle(StrokeStyle(lineWidth: 2))
            }
            ForEach(data.projection, id: \.date) { point in
                LineMark(
                    x: .value("Time", point.date), y: .value("BAC", point.bac),
                    series: .value("Series", "Projection")
                )
                .foregroundStyle(DSColor.water)
                .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
            }
            RuleMark(x: .value(data.isFinished ? "Night ended" : "Now", data.current.date))
                .foregroundStyle(DSColor.textSecondary.opacity(0.45))
            ForEach(data.hours) { hour in
                PointMark(x: .value("Drinks logged", hour.firstDrinkTime), y: .value("BAC", data.bac(at: hour.firstDrinkTime)))
                    .foregroundStyle(DSColor.accent)
                    .symbolSize(18)
            }
            if let related {
                RuleMark(x: .value("Related time", related))
                    .foregroundStyle(DSColor.accent.opacity(0.55))
                    .lineStyle(StrokeStyle(dash: [3, 3]))
                PointMark(x: .value("Related time", related), y: .value("Estimated BAC", data.bac(at: related)))
                    .foregroundStyle(DSColor.accent)
                    .symbolSize(32)
            }
            if time != data.current.date {
                RuleMark(x: .value("Selected time", time))
                    .foregroundStyle(DSColor.textPrimary.opacity(0.35))
            }
            PointMark(x: .value("Selected time", time), y: .value("Estimated BAC", data.bac(at: time)))
                .foregroundStyle(DSColor.textPrimary)
                .symbolSize(40)
        }
        .chartXScale(domain: data.start...data.end)
        .chartYScale(domain: 0...data.yMax)
        .chartXSelection(value: $selection)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: data.xStrideHours)) { value in
                AxisGridLine().foregroundStyle(DSColor.separator)
                // The stride keeps labels apart in the usual case; collision
                // resolution is the net for a locale or width that still packs
                // them too close, so one gets dropped instead of overlapping.
                AxisValueLabel(collisionResolution: .greedy) {
                    if let date = value.as(Date.self) {
                        // Minutes are what made these labels wide enough to
                        // collide, and the selection readout below already
                        // shows them to the minute.
                        Text(date, format: .dateTime.hour())
                            .dsText(.footnote, color: DSColor.textSecondary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(DSColor.separator)
                AxisValueLabel {
                    if let bac = value.as(Double.self) {
                        Text(BACFormat.text(bac, .limit))
                            .dsText(.footnote, color: DSColor.textSecondary)
                    }
                }
            }
        }
        .accessibilityLabel("Estimated BAC over time")
        .accessibilityHint("Select a time to see the estimate and the drinks logged that hour")
    }
}

private struct NightBACSelection: View {
    let data: NightBACChartData
    let selection: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let time = selection.map { min(max($0, data.start), data.end) } ?? data.current.date
        let isFuture = time > data.current.date
        let bac = data.bac(at: time)
        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            NightBACChartRow(typeSize) {
                HStack(spacing: DSSpacing.xs) {
                    Text(NightReview.time(time))
                    if time == data.current.date {
                        Text(data.isFinished ? "Night ended" : "Now").foregroundStyle(DSColor.textSecondary)
                    } else if isFuture {
                        Text("Projected").foregroundStyle(DSColor.water)
                    }
                }
            } trailing: {
                Text(BACFormat.percent(bac) + " BAC")
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText(value: bac * 1000))
            }
            .dsText(.body, weight: .semibold, color: DSColor.textPrimary)
            Group {
                if isFuture {
                    Text("Assumes no more drinks.")
                } else if let hour = data.hour(containing: time) {
                    Text("This hour · \(hour.summary)")
                } else {
                    Text("No drinks logged this hour.")
                }
            }
            .dsText(.footnote, color: DSColor.textSecondary)
        }
    }
}

/// A row of the card, one under the other at the accessibility text sizes, where side by side
/// the words would break: what it says, then what sits at its end.
private struct NightBACChartRow<Leading: View, Trailing: View>: View {
    private let typeSize: DynamicTypeSize
    private let leading: Leading
    private let trailing: Trailing

    init(_ typeSize: DynamicTypeSize, @ViewBuilder leading: () -> Leading,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.typeSize = typeSize
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                leading
                trailing
            }
        } else {
            HStack(spacing: DSSpacing.s) {
                leading
                Spacer(minLength: DSSpacing.xxs)
                trailing
            }
        }
    }
}
