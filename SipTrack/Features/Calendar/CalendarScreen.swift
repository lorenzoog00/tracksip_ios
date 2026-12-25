import SwiftUI

/// The Calendar. It keeps the month shown and the open day, reads the nights from
/// `NightStore` and hands them to `CalendarContent` as a `CalendarSnapshot`.
struct CalendarScreen: View {
    @Environment(NightStore.self) private var nights
    @Environment(ProfileStore.self) private var profile
    @State private var month: Date
    @State private var selectedDay: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic

    init(month: Date = Date(), selectedDay: Date? = nil) {
        _month = State(initialValue: month)
        _selectedDay = State(initialValue: selectedDay)
    }

    var body: some View {
        ScrollView {
            CalendarContent(snapshot: snapshot, onStepMonth: stepMonth, onSelectDay: toggle)
                .padding(.horizontal, DSSpacing.m)
                .padding(.top, DSSpacing.xs)
                .padding(.bottom, DSSpacing.xl)
        }
        .background(DSColor.background)
        .navigationTitle("Calendar")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var snapshot: CalendarSnapshot {
        CalendarSnapshot.make(
            month: month, selectedDay: selectedDay, events: nights.visibleEvents,
            facts: CalendarNightFacts(
                drinks: nights.totalDrinks(for:),
                calories: nights.totalCalories(for:),
                peakBAC: nights.peakBAC(for:),
                hasMedia: { NightPhotoStore.hasMedia(eventId: $0) }
            ),
            showsCalories: profile.showsCalories
        )
    }

    private func stepMonth(_ step: Int) {
        guard let next = Calendar.current.date(byAdding: .month, value: step, to: month) else { return }
        withAnimation(reduceMotion ? nil : DSMotion.travel) { month = next }
    }

    /// Opens the day, or closes it when it is already open.
    private func toggle(_ day: CalendarSnapshot.Day) {
        playHaptic(.selection)
        withAnimation(reduceMotion ? nil : DSMotion.settle) {
            selectedDay = day.isSelected ? nil : day.date
        }
    }
}
