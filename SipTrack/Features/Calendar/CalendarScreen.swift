import SwiftUI

/// The Calendar. It keeps the month shown and the open day, reads the nights from app
/// state and hands them to `CalendarContent` as a `CalendarSnapshot`.
struct CalendarScreen: View {
    @EnvironmentObject private var appState: AppState
    @State private var month: Date
    @State private var selectedDay: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
            month: month, selectedDay: selectedDay, events: appState.visibleEvents,
            facts: CalendarNightFacts(
                drinks: appState.totalDrinks(for:),
                calories: appState.totalCalories(for:),
                peakBAC: appState.peakBAC(for:),
                hasMedia: { NightPhotoStore.hasMedia(eventId: $0) }
            ),
            showsCalories: appState.showsCalories
        )
    }

    private func stepMonth(_ step: Int) {
        if let next = Calendar.current.date(byAdding: .month, value: step, to: month) {
            month = next
        }
    }

    /// Opens the day, or closes it when it is already open.
    private func toggle(_ day: Date) {
        let isOpen = selectedDay.map { Calendar.current.isDate($0, inSameDayAs: day) } ?? false
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            selectedDay = isOpen ? nil : day
        }
    }
}
