import SwiftUI

/// How drunk, as a picture: a glass that fills with water in the level's colour, the BAC
/// number in it, and every level's name beside it, the one you are at lit up.
/// It never says anyone may drive.
struct NightGlass: View {
    let bac: Double
    /// Until the night is back to zero for good (`NightStore.hoursToSober`).
    let hoursToSober: Double
    /// The driving limit, drawn across the glass; nil outside driving mode.
    let limit: Double?
    /// How many drinks are logged: a change makes the water slosh. BAC itself rises as the
    /// drink is absorbed, so the tap would otherwise show nothing at first.
    let pours: Int
    let height: CGFloat
    /// False while another tab covers this screen, so the water rests.
    let isOnScreen: Bool

    /// Where the glass is, for the one that drains when the night ends to start from
    /// (`NightOverHost`); nil with no night screen up.
    static var frameOnScreen: CGRect?

    /// The number's height, and the limit's label beside the glass, as shares and sizes of
    /// the drawing.
    private static let numberShare: CGFloat = 0.17
    private static let limitLabel = CGSize(width: 34, height: 28)
    /// Water finding its level: slow, and a little past it before it rests.
    private static let liquid: Animation = .spring(response: 0.9, dampingFraction: 0.65)
    /// The number's digits rolling to a new level.
    private static let roll: Animation = .snappy

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sloshedAt = Date.distantPast
    @State private var showsLevels = false

    private var stage: IntoxicationStage { IntoxicationStage.stage(for: bac) }
    private var fill: Double { IntoxicationStage.glassFill(for: bac) }
    private var width: CGFloat { height * 0.62 }
    private var bandHeight: CGFloat { height / CGFloat(IntoxicationStage.all.count) }

    var body: some View {
        VStack(spacing: DSSpacing.xs) {
            HStack(alignment: .top, spacing: DSSpacing.s) {
                glass
                levelScale
            }
            .frame(maxWidth: .infinity)
            // A drawing: its words keep their size in the glass whatever the text size.
            .dynamicTypeSize(.large)

            VStack(spacing: DSSpacing.xxs) {
                if bac > 0 {
                    let countdown = DriveCountdown(hoursRemaining: hoursToSober)
                    Text("\(countdown.compactText) to sober")
                        .dsText(.headline, color: DSColor.textPrimary)
                }
                Text(stage.blurb)
                    .dsText(.body, color: DSColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, DSSpacing.l)
            }
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topTrailing) { infoButton }
        .onChange(of: pours) { _, _ in sloshedAt = Date() }
        .sheet(isPresented: $showsLevels) {
            NavigationStack {
                LearnScreen()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsLevels = false }
                        }
                    }
            }
        }
    }

    private var glass: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !isOnScreen)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let phase = reduceMotion ? 0 : time * 2.2
            // A pour kicks the water, which settles again in a couple of seconds.
            let since = max(0, context.date.timeIntervalSince(sloshedAt))
            let swell: CGFloat = reduceMotion ? 2 : 3 + 8 * CGFloat(exp(-since / 0.8))
            let front = NightWave(level: fill, phase: phase, swell: swell)

            ZStack {
                GlassShape()
                    .fill(DSColor.textPrimary.opacity(0.04))

                ZStack {
                    NightWave(level: fill, phase: -phase * 0.7 + 2, swell: swell * 0.8)
                        .fill(stage.color.opacity(0.4))
                        .animation(levelAnimation, value: fill)
                    front
                        .fill(LinearGradient(colors: [stage.color, stage.color.opacity(0.75)],
                                             startPoint: .top, endPoint: .bottom))
                        .animation(levelAnimation, value: fill)
                }
                .clipShape(GlassShape())

                if let limit {
                    limitLine(limit)
                }

                // White above the water, dark where the water covers it.
                number(DSColor.textPrimary)
                number(stage.onColor)
                    .mask {
                        front
                            .fill(.black)
                            .animation(levelAnimation, value: fill)
                    }

                GlassShape(openTop: true)
                    .stroke(DSColor.textPrimary.opacity(0.28), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
        .frame(width: width, height: height)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { Self.frameOnScreen = $0 }
        .onDisappear { Self.frameOnScreen = nil }
        .overlay(alignment: .topLeading) {
            if let limit { limitLabel(limit) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Blood alcohol \(BACFormat.spoken(bac, .glance)), \(stage.name)")
    }

    private var levelAnimation: Animation {
        reduceMotion ? DSMotion.fade : Self.liquid
    }

    /// The level in the glass, the display style scaled to the glass's height.
    private func number(_ color: Color) -> some View {
        VStack(spacing: 0) {
            Text(BACFormat.text(bac, .glance))
                .dsNumber(.display, weight: .bold)
                .contentTransition(.numericText(value: bac))
            Text("BAC %")
                .dsText(.caption)
                .opacity(0.75)
        }
        .foregroundStyle(color)
        .scaleEffect(height * Self.numberShare / DSTextStyle.display.size)
        .frame(width: width, height: height)
        .offset(y: height * 0.22)
        .animation(Self.roll, value: bac)
    }

    private func limitY(_ limit: Double) -> CGFloat {
        height * CGFloat(1 - IntoxicationStage.glassFill(for: limit))
    }

    private func limitLine(_ limit: Double) -> some View {
        Path { path in
            path.move(to: CGPoint(x: width * 0.08, y: limitY(limit)))
            path.addLine(to: CGPoint(x: width * 0.92, y: limitY(limit)))
        }
        .stroke(DSColor.danger, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
        .frame(width: width, height: height)
    }

    private func limitLabel(_ limit: Double) -> some View {
        Text("Limit\n\(BACFormat.text(limit, .limit))")
            .dsText(.caption, weight: .bold, color: DSColor.danger)
            .multilineTextAlignment(.trailing)
            .minimumScaleFactor(0.8)
            .frame(width: Self.limitLabel.width, height: Self.limitLabel.height, alignment: .trailing)
            .offset(x: -(Self.limitLabel.width + DSSpacing.xxs), y: limitY(limit) - Self.limitLabel.height / 2)
    }

    /// A name in each band, lowest at the bottom. No cutoffs: printed between the names they
    /// read as values of their own, and the number in the glass already says where you are.
    private var levelScale: some View {
        let levels = IntoxicationStage.all
        return ZStack(alignment: .topLeading) {
            ForEach(levels.indices, id: \.self) { index in
                let level = levels[index]
                let isCurrent = level.name == stage.name
                Text(level.name)
                    .dsText(isCurrent ? .title : .footnote, weight: isCurrent ? .bold : .medium,
                            color: isCurrent ? level.color : DSColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: DSSize.glassScale, height: bandHeight, alignment: .leading)
                    .offset(y: height - CGFloat(index + 1) * bandHeight)
            }
        }
        .frame(width: DSSize.glassScale, height: height, alignment: .topLeading)
        .animation(DSMotion.settle, value: stage.name)
        .accessibilityHidden(true)
    }

    private var infoButton: some View {
        Button { showsLevels = true } label: {
            Image(systemName: "info.circle.fill")
                .dsText(.title, weight: .regular, color: DSColor.textSecondary)
                .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(DSPlainButtonStyle())
        .padding(.trailing, DSSpacing.xxs)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel("What the levels mean")
    }
}

/// A tumbler: wider at the top, rounded at the bottom.
struct GlassShape: Shape {
    /// Leaves the rim off, for the outline.
    var openTop = false

    func path(in rect: CGRect) -> Path {
        let taper = rect.width * 0.09
        let corner = rect.width * 0.11
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + taper, y: rect.maxY - corner))
        path.addQuadCurve(to: CGPoint(x: rect.minX + taper + corner, y: rect.maxY),
                          control: CGPoint(x: rect.minX + taper, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - taper - corner, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - taper, y: rect.maxY - corner),
                          control: CGPoint(x: rect.maxX - taper, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        if !openTop { path.closeSubpath() }
        return path
    }
}

/// Water up to `level` of the height, with a wavy surface.
struct NightWave: Shape {
    var level: Double
    var phase: Double
    var swell: CGFloat

    // Only the level animates; the wave moves with the clock.
    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard level > 0.001 else { return path }
        let depth = rect.height * CGFloat(min(level, 1))
        let surface = rect.maxY - depth
        let height = min(swell, depth)
        func y(at x: CGFloat) -> CGFloat {
            let turns = Double((x - rect.minX) / max(1, rect.width))
            return surface + height * CGFloat(sin(turns * 2 * .pi * 1.3 + phase))
        }
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for x in stride(from: rect.minX, to: rect.maxX, by: 4) {
            path.addLine(to: CGPoint(x: x, y: y(at: x)))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: y(at: rect.maxX)))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
