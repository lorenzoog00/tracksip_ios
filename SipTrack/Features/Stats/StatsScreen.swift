import SwiftUI

/// The three views of Stats.
enum StatsTab: String, CaseIterable {
    case allTime = "All time"
    case monthly = "Monthly"
    case compare = "Compare"
}

/// Stats: every night, one month, or two periods side by side. It reads the nights from
/// `NightStore`, works the numbers out with `AnalyticsEngine` and `StatsTrends`, and hands
/// them to the section of the chosen tab.
struct StatsScreen: View {
    @Environment(NightStore.self) private var nights
    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(ProfileStore.self) private var profile
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab: StatsTab
    @State private var monthOffset = 0
    @State private var periodA: ComparePeriod
    @State private var periodB: ComparePeriod

    init(tab: StatsTab = .allTime, comparing periods: (a: ComparePeriod, b: ComparePeriod) = (.lastMonth, .thisMonth)) {
        _tab = State(initialValue: tab)
        _periodA = State(initialValue: periods.a)
        _periodB = State(initialValue: periods.b)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DSSegmentedControl(selection: $tab, segments: StatsTab.allCases.map { (value: $0, title: String(localized: String.LocalizationValue($0.rawValue))) })
                    .padding(.bottom, DSSpacing.m)
                switch tab {
                case .allTime:
                    AllTimeSection(
                        stats: AnalyticsEngine.allTime(events: nights.events, entries: nights.entries, foods: nights.foodEntries,
                                                       drinkTypes: catalog.allDrinkTypes, profile: profile.userProfile),
                        weeks: StatsTrends.weekly(events: nights.events, entries: nights.entries),
                        weekdays: StatsTrends.dayOfWeek(events: nights.events, entries: nights.entries),
                        showsCalories: profile.showsCalories
                    )
                case .monthly:
                    MonthlySection(title: monthTitle, stats: monthly, canGoForward: monthOffset < 0,
                                   showsCalories: profile.showsCalories) { step in
                        withAnimation(reduceMotion ? nil : DSMotion.travel) { monthOffset = min(monthOffset + step, 0) }
                    }
                case .compare:
                    CompareSection(a: period(periodA), b: period(periodB),
                                   periodA: $periodA, periodB: $periodB,
                                   showsCalories: profile.showsCalories)
                }
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.top, DSSpacing.xs)
            .padding(.bottom, DSSpacing.xl)
        }
        .background(DSColor.background)
        .navigationTitle("Stats")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var shownMonth: Date {
        Calendar.current.date(byAdding: .month, value: monthOffset, to: Date()) ?? Date()
    }

    private var monthTitle: String {
        AppDates.formatter("MMMM yyyy").string(from: shownMonth)
    }

    private var monthly: MonthlyStats {
        let month = Calendar.current.dateComponents([.year, .month], from: shownMonth)
        return AnalyticsEngine.monthly(
            year: month.year ?? 0, month: month.month ?? 0, events: nights.events, entries: nights.entries,
            foods: nights.foodEntries,
            drinkTypes: catalog.allDrinkTypes, profile: profile.userProfile
        )
    }

    private func period(_ period: ComparePeriod) -> PeriodStats {
        let range = period.dateRange()
        return AnalyticsEngine.period(
            from: range.from, to: range.to, label: String(localized: String.LocalizationValue(period.rawValue)),
            events: nights.events, entries: nights.entries, foods: nights.foodEntries,
            drinkTypes: catalog.allDrinkTypes, profile: profile.userProfile
        )
    }
}
