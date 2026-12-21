import SwiftUI

/// The end of a night: the glass drains, the moon redraws the night's BAC with a star for
/// each drink, then "Night over" and the numbers. Once it has played, dragging the graph
/// replays the night under the finger. A tap skips to the end.
struct NightOverView: View {
    let summary: NightOverSummary
    /// Where the night screen's glass is, for this one to start from; nil starts in the middle.
    let glassStart: CGRect?
    let onSeeNight: () -> Void
    let onDone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt: Date
    @State private var settled = false
    /// How far through the night the finger is. SwiftUI clears it when the drag ends or is
    /// taken over.
    @GestureState private var scrub: Double? = nil
    /// Where the finger let go, for the moon to run back to the end from.
    @State private var released: Release?
    @State private var hasDragged = false

    private struct Release {
        let from: Double
        let at: Date
    }

    /// Room around the graph for the moon and the stars.
    private static let inset: CGFloat = 18
    private static let glassSize = CGSize(width: 142, height: 230)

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
        .background(AppColors.background.ignoresSafeArea())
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
            let left = NightOverTiming.length - Date().timeIntervalSince(startedAt)
            try? await Task.sleep(for: .seconds(max(0, left)))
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
        withAnimation(.easeOut(duration: 0.25)) { settled = true }
        Haptics.shared.play(.light)
    }

    private func dragged(from old: Double?, to new: Double?) {
        if let old, let new {
            // A tick for each drink the finger passes.
            if summary.moment(at: old).drinks != summary.moment(at: new).drinks {
                Haptics.shared.play(.selection)
            }
        } else if let old {
            released = reduceMotion ? nil : Release(from: old, at: Date())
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
                    .fill(Color.white.opacity(0.04))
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
                    .stroke(Color.white.opacity(0.28), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .opacity(opacity)
            .accessibilityHidden(true)
        }
    }

    /// The number as the night screen's glass shows it.
    private func glassNumber(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text(BACText.friendly(summary.bacNow))
                .font(.system(size: height * 0.17, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text("BAC %")
                .font(.system(size: 12, weight: .semibold))
                .opacity(0.75)
        }
        .foregroundStyle(AppColors.text)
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
            Spacer(minLength: 8)
            readout(moment, t: t)
                .frame(height: 66)
            graph(moment, fraction: fraction, clock: clock)
                .frame(minHeight: 130, maxHeight: 220)
                .layoutPriority(1)
                .opacity(sky)
            HStack {
                Text(NightReview.time(summary.start))
                Spacer()
                Text(NightReview.time(summary.end))
            }
            .font(.system(size: 13))
            .foregroundStyle(AppColors.textSecondary)
            .opacity(sky)
            titleBlock
                .padding(.top, 24)
                .opacity(title)
                .offset(y: 10 * (1 - CGFloat(NightOverTiming.ease(title))))
            stats(moment)
                .padding(.top, 26)
                .opacity(sky)
            Spacer(minLength: 16)
            buttons
                .opacity(NightOverTiming.buttons(t))
                .allowsHitTesting(settled)
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    /// The BAC under the finger. Before the first drag, the invitation to.
    private func readout(_ moment: NightOverSummary.Moment, t: Double) -> some View {
        ZStack {
            if scrub != nil {
                let stage = IntoxicationStage.stage(for: moment.bac)
                VStack(spacing: 2) {
                    Text(String(format: "%.3f", moment.bac))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(stage.color)
                    Text("\(stage.name) · \(NightReview.time(moment.time))")
                        .font(.system(size: 14, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(AppColors.textSecondary)
                }
            } else if summary.hasCurve, !hasDragged {
                Label("Drag to replay your night", systemImage: "hand.draw")
                    .font(.system(size: 14))
                    .foregroundStyle(AppColors.textSecondary)
                    .opacity(NightOverTiming.buttons(t))
            }
        }
    }

    private var titleBlock: some View {
        VStack(spacing: 8) {
            Text("Night over")
                .font(.system(size: 34, weight: .bold, design: .serif))
                .foregroundStyle(AppColors.text)
                .accessibilityAddTraits(.isHeader)
            if let reason = summary.reason {
                Text(reason)
                    .font(.system(size: 15))
                    .foregroundStyle(AppColors.textSecondary)
            }
            if let still = summary.stillDrunk {
                Text(still)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(AppColors.accent)
            }
        }
        .multilineTextAlignment(.center)
    }

    private func stats(_ moment: NightOverSummary.Moment) -> some View {
        let minutes = Int(moment.time.timeIntervalSince(summary.start) / 60)
        return HStack(spacing: 8) {
            stat("\(moment.drinks)", moment.drinks == 1 ? "drink" : "drinks")
            stat(String(format: "%.3f", moment.peak), "peak BAC")
            stat(NightReview.duration(minutes), "out")
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppColors.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(AppColors.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var buttons: some View {
        VStack(spacing: 4) {
            Button(action: onSeeNight) {
                Text("See the whole night")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(AppColors.accent, in: Capsule())
                    .contentShape(Capsule())
            }
            Button(action: onDone) {
                Text("Done")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(AppColors.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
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
                if scrub != nil {
                    dropLine(from: moon, in: plot)
                }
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
        .accessibilityValue("Peak \(String(format: "%.3f", summary.peak)) percent")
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
        .stroke(AppColors.border, lineWidth: 1)
    }

    /// The night's BAC, bright up to `x` and dim past it.
    private func curve(upTo x: CGFloat, in plot: CGSize) -> some View {
        let line = summary.curve(in: plot).offsetBy(dx: Self.inset, dy: Self.inset)
        let style = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
        return ZStack {
            line
                .stroke(AppColors.accent.opacity(0.25), style: style)
                .opacity(settled ? 1 : 0)
            line
                .stroke(AppColors.accent, style: style)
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
        .stroke(Color.white.opacity(0.18), lineWidth: 1)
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
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(.white)
            .scaleEffect(scale)
            .opacity(opacity)
            .position(place(summary.moment(at: at), in: plot))
    }

    private var moonMark: some View {
        Image(systemName: "moon.fill")
            .font(.system(size: 26))
            .foregroundStyle(AppColors.accentWarm)
            .shadow(color: AppColors.accentGlow, radius: 10)
            .background {
                Circle()
                    .fill(AppColors.background)
                    .frame(width: 36, height: 36)
            }
            .scaleEffect(scrub == nil ? 1 : 1.2)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: scrub == nil)
    }
}

extension NightOverSummary {
    /// The night's BAC curve, drawn in `size`.
    func curve(in size: CGSize) -> Path {
        Path(path.cgPath(in: size, yMax: path.yMax(ceiling: nil)))
    }
}

// MARK: - Over the app

/// Plays the "Night over" screen over the app when a night ends, wherever that happens: End,
/// the Watch, or a quiet night the app ended itself. It waits until the app is open with
/// its launch logo gone.
struct NightOverHost: ViewModifier {
    /// The Nights stack, which the screen's buttons move.
    @Binding var path: NavigationPath
    /// The tabs are on screen.
    let isReady: Bool

    @EnvironmentObject private var appState: AppState
    @Environment(Router.self) private var router
    @ObservedObject private var launch = LaunchFeedState.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var shown: Shown?

    private struct Shown {
        let summary: NightOverSummary
        let glassStart: CGRect?
    }

    private var canStart: Bool {
        appState.nightEnding != nil && shown == nil && isReady && !launch.isCovered
            && scenePhase == .active
            // A tapped morning notification: its check-in is a sheet over this.
            && router.pendingCheckIn == nil
    }

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(shown != nil)
            .overlay {
                if let shown {
                    NightOverView(
                        summary: shown.summary,
                        glassStart: shown.glassStart,
                        onSeeNight: { seeNight(shown.summary) },
                        onDone: { done(shown.summary) }
                    )
                    .transition(.opacity)
                }
            }
            .onChange(of: canStart, initial: true) { _, ready in
                if ready { start() }
            }
            // A new night, or a sign-out.
            .onChange(of: appState.nightEnding) { _, ending in
                if ending == nil, shown != nil { hide() }
            }
    }

    private func start() {
        guard let ending = appState.nightEnding else { return }
        guard let night = appState.events.first(where: { $0.id == ending.eventId }), !night.isActive else {
            appState.nightEndingClosed()
            return
        }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let summary = NightOverSummary(how: ending.how, review: appState.nightStore.nightReview(for: night),
                                       bacNow: appState.nightStore.currentBAC(for: night.id))
        let onNightScreen = ending.how == .you && router.selectedTab == .home
        appState.nightEndingPlayed()
        withAnimation(.easeOut(duration: 0.3)) {
            shown = Shown(summary: summary, glassStart: onNightScreen ? NightGlass.frameOnScreen : nil)
        }
    }

    /// The full summary, on Nights. A night screen already there has turned into it.
    private func seeNight(_ summary: NightOverSummary) {
        router.selectedTab = .home
        if path != stack(.event(summary.eventId)) { setPath(stack(.summary(summary.eventId))) }
        appState.nightEndingClosed()
    }

    /// Off the night that ended, back to Nights' own page. A night that ended by itself
    /// leaves any other page where it is.
    private func done(_ summary: NightOverSummary) {
        if summary.how == .you || path == stack(.event(summary.eventId)) { setPath(NavigationPath()) }
        appState.nightEndingClosed()
    }

    private func stack(_ route: Route) -> NavigationPath {
        var stack = NavigationPath()
        stack.append(route)
        return stack
    }

    /// Under the screen, so nothing slides about as it fades.
    private func setPath(_ new: NavigationPath) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { path = new }
    }

    private func hide() {
        withAnimation(.easeOut(duration: 0.3)) { shown = nil }
    }
}
