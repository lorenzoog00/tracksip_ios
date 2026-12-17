import SwiftUI

/// What the ring shows, worked out by the screen.
nonisolated struct NightsRingValues: Equatable {
    var period: RingPeriod
    var metric: RingMetric
    /// The chosen number over the period.
    var value: Double
    var nights: Int
    var days: Int
    /// The share of the period's days with a night, 0 to 1: how full the ring is.
    var share: Double
    /// The custom range's two days, under the ring while the period is the custom one.
    var rangeText: String
    /// What the number's menu offers.
    var metricChoices: [RingMetric]
}

/// The period picker over the ring, with the chosen number in the middle. Tap the number to
/// choose what it counts; swipe the ring or use the picker to change the period.
struct NightsPeriodHero: View {
    private let values: NightsRingValues
    private let onChoosePeriod: (RingPeriod) -> Void
    private let onSwipeToPeriod: (RingPeriod) -> Void
    private let onChooseMetric: (RingMetric) -> Void
    private let onPickRange: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false
    @State private var pull: CGFloat = 0

    /// - Parameters:
    ///   - onChoosePeriod: A segment of the picker was tapped, the selected one included.
    ///   - onSwipeToPeriod: The ring was swiped to the next or the previous period.
    ///   - onPickRange: The custom range under the ring was tapped.
    init(values: NightsRingValues,
         onChoosePeriod: @escaping (RingPeriod) -> Void,
         onSwipeToPeriod: @escaping (RingPeriod) -> Void,
         onChooseMetric: @escaping (RingMetric) -> Void,
         onPickRange: @escaping () -> Void) {
        self.values = values
        self.onChoosePeriod = onChoosePeriod
        self.onSwipeToPeriod = onSwipeToPeriod
        self.onChooseMetric = onChooseMetric
        self.onPickRange = onPickRange
    }

    var body: some View {
        VStack(spacing: DSSpacing.m) {
            DSSegmentedControl<RingPeriod>(
                selection: Binding(get: { values.period }, set: { onChoosePeriod($0) }),
                segments: RingPeriod.allCases.map { (value: $0, title: $0.title) }
            )
            ring
            if values.period == .custom {
                Button(action: onPickRange) {
                    Label(values.rangeText, systemImage: "calendar")
                }
                .buttonStyle(.dsPill)
                .accessibilityHint("Changes the custom range")
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.85).delay(0.15)) {
                drawn = true
            }
        }
    }

    private var settle: Animation? {
        reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8)
    }

    private var ring: some View {
        DSRing(progress: drawn ? values.share : 0) {
            metricMenu
        }
        .offset(x: pull)
        // Sideways only, so a scroll that starts on the ring still scrolls.
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    pull = value.translation.width / 4
                }
                .onEnded { value in
                    withAnimation(settle) { pull = 0 }
                    let width = value.translation.width
                    guard abs(width) > 40, abs(width) > abs(value.translation.height) else { return }
                    onSwipeToPeriod(values.period.stepped(by: width < 0 ? 1 : -1))
                }
        )
    }

    /// The number, and what it counts, with a menu to count something else.
    private var metricMenu: some View {
        let number = values.metric.formatted(values.value)
        let unit = values.metric.unit(values.value)
        let detail = values.metric.detail(nights: values.nights, days: values.days)
        return Menu {
            Picker("Show", selection: Binding(get: { values.metric }, set: { onChooseMetric($0) })) {
                ForEach(values.metricChoices, id: \.self) { option in
                    Label(option.title, systemImage: option.icon).tag(option)
                }
            }
        } label: {
            VStack(spacing: DSSpacing.xxs) {
                Text(number)
                    .dsText(.display)
                    .monospacedDigit()
                    // Amber only when the number is an alcohol level.
                    .foregroundStyle(values.metric == .peakBAC ? DSColor.accent : DSColor.textPrimary)
                    .minimumScaleFactor(0.4)
                    .contentTransition(.numericText(value: values.value))
                HStack(spacing: DSSpacing.xxs) {
                    Text(unit)
                    Image(systemName: "chevron.down")
                        .imageScale(.small)
                }
                .dsText(.footnote, weight: .semibold)
                .foregroundStyle(DSColor.textPrimary)
                .minimumScaleFactor(0.6)
                Text(detail)
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                    .minimumScaleFactor(0.6)
            }
            .lineLimit(1)
            // The ring grows with the text, but less than its two small lines do: past
            // this size they would push the number into the ring.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("\(number) \(unit), \(detail), \(values.period.title)")
        .accessibilityHint("Chooses what the ring counts")
    }
}
