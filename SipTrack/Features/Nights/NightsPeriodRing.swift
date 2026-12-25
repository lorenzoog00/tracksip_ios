import SwiftUI

/// The chosen number over the chosen period, from the nights and the running one, for
/// `NightsPeriodHero`. It keeps the choices and the custom range, and presents its sheet.
struct NightsPeriodRing: View {
    @Environment(NightStore.self) private var nights
    @Environment(ProfileStore.self) private var profile
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic
    @AppStorage("home.ringPeriod") private var stored = RingPeriod.week.rawValue
    @AppStorage("home.ringMetric") private var storedMetric = RingMetric.drinks.rawValue
    @AppStorage("home.ringCustomFrom") private var customFrom = Date().addingTimeInterval(-89 * 86_400).timeIntervalSince1970
    @AppStorage("home.ringCustomTo") private var customTo = Date().timeIntervalSince1970
    @State private var picking = false

    private var period: RingPeriod { RingPeriod(rawValue: stored) ?? .week }
    private var metric: RingMetric { RingMetric.chosen(storedMetric, showsCalories: profile.showsCalories) }

    private var range: (from: Date, to: Date) {
        period.days(today: Date(), customFrom: Date(timeIntervalSince1970: customFrom),
                    customTo: Date(timeIntervalSince1970: customTo), calendar: .current)
    }

    var body: some View {
        NightsPeriodHero(
            values: values,
            onChoosePeriod: { option in
                choose(option)
                if option == .custom { picking = true }
            },
            onSwipeToPeriod: { choose($0) },
            onChooseMetric: { chooseMetric($0) },
            onPickRange: { picking = true }
        )
        // By day: a range never chosen has the time of each redraw in it, and would always move.
        .animation(move, value: period == .custom ? [range.from, range.to] : [])
        .sheet(isPresented: $picking) {
            NightsRangePicker(from: $customFrom, to: $customTo)
        }
    }

    private var values: NightsRingValues {
        let calendar = Calendar.current
        let range = range
        let metric = metric
        let counted = RingPeriod.nights(nights.visibleEvents + [nights.activeEvent].compactMap { $0 },
                                        in: range, calendar: calendar)
        // Only what the chosen number needs: the peak is worked out night by night.
        let numbers = counted.map { night in
            NightNumbers(
                drinks: nights.totalDrinks(for: night.id),
                calories: metric == .calories ? nights.totalCalories(for: night.id) : 0,
                peakBAC: metric == .peakBAC ? nights.peakBAC(for: night) : 0
            )
        }
        let out = Set(counted.map { calendar.startOfDay(for: $0.startTime) }).count
        let days = (calendar.dateComponents([.day], from: range.from, to: range.to).day ?? 0) + 1
        let formatter = AppDates.formatter("d MMM")
        return NightsRingValues(
            period: period, metric: metric, value: metric.value(of: numbers), nights: counted.count,
            days: days, share: Double(out) / Double(max(1, days)),
            rangeText: period == .custom ? "\(formatter.string(from: range.from)) – \(formatter.string(from: range.to))" : "",
            metricChoices: RingMetric.choices(showsCalories: profile.showsCalories))
    }

    /// Whatever changes what the ring shows moves it the same way.
    private var move: Animation? { reduceMotion ? nil : DSMotion.travel }

    private func chooseMetric(_ next: RingMetric) {
        guard next != metric else { return }
        playHaptic(.selection)
        withAnimation(move) { storedMetric = next.rawValue }
    }

    private func choose(_ next: RingPeriod) {
        guard next != period else { return }
        playHaptic(.selection)
        withAnimation(move) { stored = next.rawValue }
    }
}

private struct NightsRangePicker: View {
    @Binding var from: Double
    @Binding var to: Double
    @Environment(\.dismiss) private var dismiss

    private func date(_ value: Binding<Double>) -> Binding<Date> {
        Binding(get: { Date(timeIntervalSince1970: value.wrappedValue) },
                set: { value.wrappedValue = $0.timeIntervalSince1970 })
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("From", selection: date($from), in: ...Date(), displayedComponents: .date)
                DatePicker("To", selection: date($to), in: ...Date(), displayedComponents: .date)
            }
            .navigationTitle("Custom range")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
    }
}
