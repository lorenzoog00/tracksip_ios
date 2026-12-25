import SwiftUI

/// The ceiling picker of a new night: a track painted with the stages of the live BAC, Sober
/// to Drunk, and a thumb dragged to the highest BAC the person wants tonight. Dragging to the
/// start turns the ceiling off.
struct NightCeilingMeter: View {
    @Binding var targetBAC: Double?
    @Environment(\.playHaptic) private var playHaptic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isDragging = false

    private static let stages = Array(IntoxicationStage.all.prefix(5))
    private static let maxBAC = 0.20
    private static let snap = 0.005
    /// The ceiling "Set a ceiling" starts from.
    private static let suggested = 0.05

    private var stage: IntoxicationStage? { targetBAC.map { IntoxicationStage.stage(for: $0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            header
            track
            labels
            footer
        }
    }

    private var header: some View {
        HStack(spacing: DSSpacing.xs) {
            Image(systemName: "gauge.with.dots.needle.67percent")
                .dsText(.headline, color: DSColor.textSecondary)
                .accessibilityHidden(true)
            Text("Tonight's Ceiling")
                .dsText(.body, weight: .medium, color: DSColor.textPrimary)
            Spacer()
            if let targetBAC, let stage {
                Text(stage.name)
                    .dsText(.caption, color: stage.color)
                Text(BACFormat.percent(targetBAC, .limit))
                    .dsNumber(.headline, weight: .bold, color: DSColor.textPrimary)
            } else {
                Text("Off")
                    .dsText(.caption, color: DSColor.textTertiary)
            }
        }
    }

    private var track: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(Self.stages, id: \.name) { stage in
                        Rectangle()
                            .fill(stage.color.opacity(targetBAC == nil ? DSOpacity.trackOff : DSOpacity.trackOn))
                            .frame(width: width * Self.share(of: stage))
                    }
                }
                .frame(height: DSSize.sliderTrack)
                .clipShape(Capsule())
                thumb(in: width)
            }
            .frame(height: DSSize.sliderThumb)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($isDragging) { _, isDragging, _ in isDragging = true }
                .onChanged { set(Self.ceiling(at: $0.location.x / width)) })
        }
        .frame(height: DSSize.sliderThumb)
        .accessibilityElement()
        .accessibilityLabel("Tonight's ceiling")
        .accessibilityValue(targetBAC.map { BACFormat.spoken($0) } ?? String(localized: "Off"))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? Self.snap : -Self.snap
            set(Self.snapped((targetBAC ?? 0) + step))
        }
    }

    /// One thumb, a dashed ring at the start while the ceiling is off, so it slides from there.
    private func thumb(in width: CGFloat) -> some View {
        let radius = DSSize.sliderThumb / 2
        let x = width * min(1, max(0, (targetBAC ?? 0) / Self.maxBAC))
        return ZStack {
            if let stage {
                Circle()
                    .fill(stage.color)
                    .overlay(Circle().stroke(DSColor.textPrimary, lineWidth: DSSize.hairline * 2))
            } else {
                Circle()
                    .stroke(DSColor.textTertiary, style: StrokeStyle(lineWidth: DSSize.hairline, dash: [3, 3]))
            }
        }
        .frame(width: DSSize.sliderThumb, height: DSSize.sliderThumb)
        .offset(x: max(-radius, min(width - radius, x - radius)))
        .animation(isDragging ? DSMotion.follow : (reduceMotion ? nil : DSMotion.settle), value: targetBAC)
    }

    private var labels: some View {
        HStack(spacing: 0) {
            ForEach(Self.stages, id: \.name) { each in
                Text(each.name)
                    .dsText(.caption, color: stage?.name == each.name ? each.color : DSColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var footer: some View {
        if targetBAC == nil {
            HStack(spacing: DSSpacing.xs) {
                Button("Set a ceiling") {
                    targetBAC = Self.suggested
                    playHaptic(.light)
                }
                .buttonStyle(.dsPill)
                Text("Drag the bar to pick a max")
                    .dsText(.footnote, color: DSColor.textTertiary)
            }
        } else {
            HStack(spacing: DSSpacing.xs) {
                Text("We'll warn before any drink that would cross it.")
                    .dsText(.footnote, color: DSColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Clear") {
                    targetBAC = nil
                    playHaptic(.light)
                }
                .buttonStyle(.dsPill)
            }
        }
    }

    // MARK: - The scale

    /// How much of the track a stage takes: its span of BAC up to `maxBAC`.
    private static func share(of stage: IntoxicationStage) -> CGFloat {
        CGFloat(max(0, min(stage.maxBAC, maxBAC) - max(stage.minBAC, 0)) / maxBAC)
    }

    /// The ceiling at a point of the track, from 0 to 1: nil below the first notch.
    static func ceiling(at point: Double) -> Double? {
        snapped(min(1, max(0, point)) * maxBAC)
    }

    private static func snapped(_ bac: Double) -> Double? {
        let notch = (min(maxBAC, bac) / snap).rounded() * snap
        return notch < snap ? nil : notch
    }

    /// A tick for each notch the ceiling moves to.
    private func set(_ next: Double?) {
        let changed = HapticSpec.selectionChanged(from: targetBAC, to: next)
        targetBAC = next
        if changed { playHaptic(.selection) }
    }
}
