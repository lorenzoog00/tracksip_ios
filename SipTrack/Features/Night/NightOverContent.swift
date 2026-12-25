import SwiftUI

/// The end of a night: the glass drains, the moon redraws the night's BAC with a star for
/// each drink, then "Night over" and the numbers. Once it has played, dragging the graph
/// replays the night under the finger. A tap skips to the end.
struct NightOverContent: View {
    let summary: NightOverSummary
    /// Where the night screen's glass is, for this one to start from; nil starts in the middle.
    let glassStart: CGRect?
    let onSeeNight: () -> Void
    let onDone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic
    @State private var startedAt: Date
    @State private var settled = false
    /// How far through the night the finger is. SwiftUI clears it when the drag ends or is
    /// taken over.
    @GestureState private var scrub: Double? = nil
    /// Where the finger let go, for the moon to run back to the end from.
    @State private var released: (from: Double, at: Date)?
    @State private var hasDragged = false

    /// The glass at rest, as the night screen draws it.
    private static let glassSize = CGSize(width: 142, height: 230)
    /// The glass's number, as a share of the glass's height.
    private static let glassNumberShare = 0.17
    /// Room around the graph for the moon and the stars.
    private static let inset: CGFloat = 18
    private static let readoutHeight: CGFloat = 66
    private static let graphHeight: ClosedRange<CGFloat> = 130...220
    private static let moonDisc: CGFloat = 36
    private static let readableWidth: CGFloat = 520

    init(summary: NightOverSummary, glassStart: CGRect?,
         onSeeNight: @escaping () -> Void, onDone: @escaping () -> Void) {
        self.summary = summary
        self.glassStart = glassStart
        self.onSeeNight = onSeeNight
        self.onDone = onDone
        // Nothing in the glass: straight to the sky.
        let skipped = summary.glassBAC > 0 ? 0 : NightOverTiming.skyStart
        _startedAt = State(initialValue: Date().addingTimeInterval(-skipped))
    }

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(paused: reduceMotion)) { context in
                let t = elapsed(at: context.date)
                let clock = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                ZStack {
                    glass(t: t, clock: clock, area: geo.frame(in: .global))
                    page(t: t, fraction: fraction(at: context.date, t: t), clock: clock)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .background(DSColor.background.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture {
            if !settled { settle() }
        }
        .accessibilityAddTraits(.isModal)
        .task {
            guard !reduceMotion else {
                settled = true
                return
            }
            await NightOverTiming.played(since: startedAt)
            guard !Task.isCancelled, !settled else { return }
            settle()
        }
        .onChange(of: scrub) { old, new in dragged(from: old, to: new) }
    }

    // MARK: - Where it is

    private func elapsed(at date: Date) -> Double {
        if settled || reduceMotion { return NightOverTiming.length }
        return min(NightOverTiming.length, max(0, date.timeIntervalSince(startedAt)))
    }

    /// How far through the night the moon is: under the finger, running back from it, or
    /// wherever the animation has it.
    private func fraction(at date: Date, t: Double) -> Double {
        if let scrub { return scrub }
        if let released {
            let back = NightOverTiming.ease(NightOverTiming.span(date.timeIntervalSince(released.at), 0, 0.6))
            return released.from + (1 - released.from) * back
        }
        return NightOverTiming.sweep(t)
    }

    private func settle() {
        withAnimation(DSMotion.fade) { settled = true }
        playHaptic(.light)
    }

    private func dragged(from old: Double?, to new: Double?) {
        if let old, let new {
            // A tick for each drink the finger passes.
            if summary.moment(at: old).drinks != summary.moment(at: new).drinks {
                playHaptic(.selection)
            }
        } else if let old {
            released = reduceMotion ? nil : (from: old, at: Date())
        } else if new != nil {
            hasDragged = true
            released = nil
        }
    }

    // MARK: - The glass

    @ViewBuilder
    private func glass(t: Double, clock: Double, area: CGRect) -> some View {
        let opacity = NightOverTiming.glass(t)
        if opacity > 0, summary.glassBAC > 0 {
            let rect = glassRect(t: t, area: area)
            let color = IntoxicationStage.stage(for: summary.glassBAC).color
            let level = IntoxicationStage.glassFill(for: summary.glassBAC) * (1 - NightOverTiming.drain(t))
            ZStack {
                GlassShape()
                    .fill(DSColor.textPrimary.opacity(0.04))
                ZStack {
                    NightWave(level: level, phase: 2 - clock * 1.5, swell: 3)
                        .fill(color.opacity(0.4))
                    NightWave(level: level, phase: clock * 2.2, swell: 4)
                        .fill(LinearGradient(colors: [color, color.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                }
                .clipShape(GlassShape())
                if summary.how == .you {
                    glassNumber(height: rect.height)
                        .opacity(NightOverTiming.number(t))
                }
                GlassShape(openTop: true)
                    .stroke(DSColor.textPrimary.opacity(0.28), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .opacity(opacity)
            .accessibilityHidden(true)
        }
    }

    /// The number as the night screen's glass shows it, sized with the glass, not the text.
    private func glassNumber(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text(BACFormat.text(summary.bacNow, .glance))
                .dsNumber(.display, weight: .bold)
                .scaleEffect(height * Self.glassNumberShare / DSTextStyle.display.size)
            Text("BAC %")
                .dsText(.caption)
                .opacity(0.75)
        }
        .foregroundStyle(DSColor.textPrimary)
        .dynamicTypeSize(.large)
        .shadow(color: .black.opacity(0.5), radius: 3)
        .offset(y: height * 0.22)
    }

    private func glassRect(t: Double, area: CGRect) -> CGRect {
        let size = Self.glassSize
        let resting = CGRect(x: (area.width - size.width) / 2, y: area.height * 0.4 - size.height / 2,
                             width: size.width, height: size.height)
        guard let start = glassStart?.offsetBy(dx: -area.minX, dy: -area.minY) else { return resting }
        let x = CGFloat(NightOverTiming.glassMove(t))
        func between(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * x }
        return CGRect(x: between(start.minX, resting.minX), y: between(start.minY, resting.minY),
                      width: between(start.width, resting.width), height: between(start.height, resting.height))
    }

    // MARK: - The page

    private func page(t: Double, fraction: Double, clock: Double) -> some View {
        let moment = summary.moment(at: fraction)
        let sky = NightOverTiming.sky(t)
        let title = NightOverTiming.title(t)
        return VStack(spacing: 0) {
            Spacer(minLength: DSSpacing.xs)
            readout(moment, t: t)
                .frame(height: Self.readoutHeight)
            graph(moment, fraction: fraction, clock: clock)
                .frame(minHeight: Self.graphHeight.lowerBound, maxHeight: Self.graphHeight.upperBound)
                .layoutPriority(1)
                .opacity(sky)
            HStack {
                Text(NightReview.time(summary.start))
                Spacer()
                Text(NightReview.time(summary.end))
            }
            .dsText(.footnote, color: DSColor.textSecondary)
            .opacity(sky)
            titleBlock
                .padding(.top, DSSpacing.l)
                .opacity(title)
                .offset(y: DSSpacing.s * (1 - CGFloat(NightOverTiming.ease(title))))
            stats(moment)
                .padding(.top, DSSpacing.l)
                .opacity(sky)
            Spacer(minLength: DSSpacing.m)
            buttons
                .opacity(NightOverTiming.buttons(t))
                .allowsHitTesting(settled)
        }
        .frame(maxWidth: Self.readableWidth)
        .padding(.horizontal, DSSpacing.l)
        .padding(.bottom, DSSpacing.xs)
    }

    /// The BAC under the finger. Before the first drag, the invitation to.
    private func readout(_ moment: NightOverSummary.Moment, t: Double) -> some View {
        ZStack {
            if scrub != nil {
                let stage = IntoxicationStage.stage(for: moment.bac)
                VStack(spacing: DSSpacing.xxs) {
                    Text(BACFormat.text(moment.bac))
                        .dsNumber(.largeTitle, color: stage.color)
                    Text("\(stage.name) · \(NightReview.time(moment.time))")
                        .dsText(.footnote, weight: .medium, color: DSColor.textSecondary)
                        .monospacedDigit()
                }
            } else if summary.hasCurve, !hasDragged {
                Label("Drag to replay your night", systemImage: "hand.draw")
                    .dsText(.footnote, color: DSColor.textSecondary)
                    .opacity(NightOverTiming.buttons(t))
            }
        }
        .animation(DSMotion.fade, value: scrub == nil)
    }

    private var titleBlock: some View {
        VStack(spacing: DSSpacing.xs) {
            Text("Night over")
                .dsText(.largeTitle, color: DSColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let reason = summary.reason {
                Text(reason)
                    .dsText(.body, color: DSColor.textSecondary)
            }
            if let still = summary.stillDrunk {
                Text(still)
                    .dsText(.body, weight: .medium, color: DSColor.accent)
            }
        }
        .multilineTextAlignment(.center)
    }

    private func stats(_ moment: NightOverSummary.Moment) -> some View {
        let minutes = Int(moment.time.timeIntervalSince(summary.start) / 60)
        return HStack(spacing: DSSpacing.xs) {
            stat("\(moment.drinks)", moment.drinks == 1 ? String(localized: "drink") : String(localized: "drinks"))
            stat(BACFormat.text(moment.peak), String(localized: "peak BAC"))
            stat(NightReview.duration(minutes), String(localized: "out"))
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: DSSpacing.xxs) {
            Text(value)
                .dsNumber(.title, color: DSColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .dsText(.footnote, color: DSColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var buttons: some View {
        VStack(spacing: DSSpacing.xxs) {
            Button("See the whole night", action: onSeeNight)
                .buttonStyle(.dsPrimary)
            Button(action: onDone) {
                Text("Done")
                    .dsText(.headline, weight: .medium, color: DSColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: DSSize.button)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DSPlainButtonStyle())
        }
    }

    // MARK: - The graph

    private func graph(_ moment: NightOverSummary.Moment, fraction: Double, clock: Double) -> some View {
        GeometryReader { geo in
            let inset = Self.inset
            let plot = CGSize(width: max(1, geo.size.width - inset * 2), height: max(1, geo.size.height - inset * 2))
            let moon = place(moment, in: plot)
            ZStack {
                baseline(plot)
                curve(upTo: moon.x, in: plot)
                dropLine(from: moon, in: plot)
                    .opacity(scrub == nil ? 0 : 1)
                    .animation(DSMotion.fade, value: scrub == nil)
                ForEach(summary.drinks.indices, id: \.self) { index in
                    star(index, fraction: fraction, clock: clock, in: plot)
                }
                moonMark
                    .position(moon)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($scrub) { value, scrub, _ in
                        scrub = min(1, max(0, Double((value.location.x - inset) / plot.width)))
                    }
            )
        }
        .allowsHitTesting(settled && summary.hasCurve)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your BAC through the night")
        .accessibilityValue(String(localized: "Peak \(BACFormat.spoken(summary.peak))"))
    }

    private func place(_ moment: NightOverSummary.Moment, in plot: CGSize) -> CGPoint {
        let point = summary.point(moment, in: plot)
        return CGPoint(x: point.x + Self.inset, y: point.y + Self.inset)
    }

    private func baseline(_ plot: CGSize) -> some View {
        Path { path in
            path.move(to: CGPoint(x: Self.inset, y: Self.inset + plot.height))
            path.addLine(to: CGPoint(x: Self.inset + plot.width, y: Self.inset + plot.height))
        }
        .stroke(DSColor.separator, lineWidth: DSSize.hairline)
    }

    /// The night's BAC, bright up to `x` and dim past it.
    private func curve(upTo x: CGFloat, in plot: CGSize) -> some View {
        let line = summary.curve(in: plot).offsetBy(dx: Self.inset, dy: Self.inset)
        let style = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
        return ZStack {
            line
                .stroke(DSColor.accent.opacity(0.25), style: style)
                .opacity(settled ? 1 : 0)
            line
                .stroke(DSColor.accent, style: style)
                .mask(alignment: .leading) {
                    Rectangle().frame(width: max(0, x))
                }
        }
    }

    private func dropLine(from moon: CGPoint, in plot: CGSize) -> some View {
        Path { path in
            path.move(to: moon)
            path.addLine(to: CGPoint(x: moon.x, y: Self.inset + plot.height))
        }
        .stroke(DSColor.textPrimary.opacity(0.18), lineWidth: DSSize.hairline)
    }

    /// One drink: pops in as the moon passes, and dims while the finger is before it.
    private func star(_ index: Int, fraction: Double, clock: Double, in plot: CGSize) -> some View {
        let at = summary.fraction(of: summary.drinks[index].time)
        let reached = fraction >= at
        let grown: Double = fraction >= 1 ? 1 : 0.4 + 0.6 * NightOverTiming.span(fraction, at, at + 0.06)
        let scale = CGFloat(reached ? grown : 0.6)
        let twinkle = 0.85 + 0.15 * sin(clock * 2 + Double(index))
        let opacity: Double = reached ? twinkle : (settled ? 0.25 : 0)
        return Image(systemName: "sparkle")
            .dsText(.footnote, weight: .bold, color: DSColor.textPrimary)
            .dynamicTypeSize(.large)
            .scaleEffect(scale)
            .opacity(opacity)
            .position(place(summary.moment(at: at), in: plot))
    }

    private var moonMark: some View {
        Image(systemName: "moon.fill")
            .dsText(.largeTitle, weight: .regular, color: DSColor.accent)
            .dynamicTypeSize(.large)
            .shadow(color: DSColor.accent.opacity(0.5), radius: 10)
            .background {
                Circle()
                    .fill(DSColor.background)
                    .frame(width: Self.moonDisc, height: Self.moonDisc)
            }
            .scaleEffect(scrub == nil || reduceMotion ? 1 : 1.2)
            .animation(DSMotion.snap, value: scrub == nil)
    }
}

extension NightOverSummary {
    /// The night's BAC curve, drawn in `size`.
    func curve(in size: CGSize) -> Path {
        Path(path.cgPath(in: size, yMax: path.yMax(ceiling: nil)))
    }
}
