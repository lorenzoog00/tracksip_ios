import SwiftUI

/// "+ Drink" from the Social hub: the night screen's drink picker in a sheet. A pick
/// runs the same driving-limit and ceiling check as the night screen before anything
/// is logged, with the same warning and choices.
struct HubDrinkSheet: View {
    let event: NightEvent
    /// Called once a drink is logged, straight away or with "Drink anyway", with the new
    /// entry's id (for the invitation's Undo).
    let onLogged: (DrinkType, String) -> Void

    @EnvironmentObject var appState: AppState
    @ObservedObject private var notices = NoticeCenter.shared
    @Environment(\.dismiss) private var dismiss

    @State private var pendingDrink: PendingDrinkWarning?
    /// Logged with "Drink anyway": this sheet closes once the warning has gone, so the
    /// two never dismiss at the same time.
    @State private var loggedFromWarning: (drink: DrinkType, entryId: String)?
    /// This sheet is closing itself: notices go back to the host underneath, so the
    /// "Heads up" for the drink just added doesn't slide down with the sheet.
    @State private var closing = false
    /// The warning's "Grab a snack": the food choice opens once the warning has gone.
    @State private var snackAfterWarning = false

    /// The stored night, so a limit or ceiling changed while the sheet is up is used.
    private var currentEvent: NightEvent {
        appState.events.first { $0.id == event.id } ?? event
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                DrinkPickerList(
                    event: currentEvent,
                    drinkTypes: appState.allDrinkTypes,
                    onPick: { dt in pick(dt, size: nil) },
                    onPickSized: { dt, size in pick(dt, size: size) }
                )
                .padding(.vertical)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle(currentEvent.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { close() }
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
        }
        // The night ended somewhere else (the night screen, the watch): nothing to add to.
        .onChange(of: appState.activeEvent?.id) { _, id in
            if id != event.id { close() }
        }
        .sheet(item: $pendingDrink, onDismiss: { afterWarning() }) { warning in
            OverLimitWarningSheet(
                warning: warning,
                onDrinkAnyway: {
                    if let entryId = addToNight(warning.drinkType, size: warning.size) {
                        loggedFromWarning = (drink: warning.drinkType, entryId: entryId)
                        // This sheet closes next, once the warning has gone.
                        closing = true
                    }
                    pendingDrink = nil
                },
                onAddWater: {
                    appState.addWater(eventId: event.id)
                    pendingDrink = nil
                },
                onAddSnack: {
                    snackAfterWarning = true
                    pendingDrink = nil
                },
                onWait: { pendingDrink = nil },
                onCancel: { pendingDrink = nil }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        // No swipe-down while a notice is up on this sheet: a size typed into "How many
        // milliliters?" must never log against a sheet that has already gone.
        .interactiveDismissDisabled(notices.current != nil)
        // The app's notices are hosted under the sheet (the custom-size prompt and the
        // food choice are two); show them on it instead, until it starts closing.
        .noticeHost(isActive: !closing)
    }

    // MARK: - Logging

    /// Same as the night screen's drink tap: warn first when the drink would cross the
    /// driving limit or the night's ceiling, otherwise log it.
    private func pick(_ dt: DrinkType, size: ServingSizeOption?) {
        guard appState.activeEvent?.id == event.id else {
            close()
            return
        }
        let sizeOverride: ServingSizeOption? = size.flatMap { $0.volumeMl == dt.defaultVolumeMl ? nil : $0 }
        guard let warning = appState.drinkWarning(for: dt, size: sizeOverride, event: currentEvent) else {
            if let entryId = addToNight(dt, size: sizeOverride) { finish(dt, entryId: entryId) }
            return
        }
        pendingDrink = warning
        Haptics.shared.play(.warning)
    }

    /// Same as the night screen's `logDrink`. The new entry's id, or nil when the night
    /// is no longer on.
    private func addToNight(_ dt: DrinkType, size: ServingSizeOption?) -> String? {
        guard appState.activeEvent?.id == event.id else { return nil }
        return appState.addDrink(
            eventId: event.id,
            drinkTypeId: dt.id,
            volumeOverride: size?.volumeMl,
            servingSizeLabel: size?.label
        )
    }

    /// Reports the drink before closing, so whoever presented this sheet already knows it
    /// by the time its onDismiss runs.
    private func finish(_ dt: DrinkType, entryId: String) {
        onLogged(dt, entryId)
        close()
    }

    /// Hands notices back to the host underneath in the same update as the dismissal.
    private func close() {
        closing = true
        dismiss()
    }

    /// Runs once the warning sheet is fully gone.
    private func afterWarning() {
        if let logged = loggedFromWarning {
            loggedFromWarning = nil
            finish(logged.drink, entryId: logged.entryId)
        } else if snackAfterWarning {
            snackAfterWarning = false
            showFoodChoice()
        }
    }

    /// "What did you eat?", on this sheet's own notice host.
    private func showFoodChoice() {
        let eventId = event.id
        NoticeCenter.shared.show(Notice(
            icon: "fork.knife",
            title: "What did you eat?",
            actions: [
                NoticeAction("Snack") {
                    appState.addFoodEntry(eventId: eventId, type: .snack)
                },
                NoticeAction("Full meal") {
                    appState.addFoodEntry(eventId: eventId, type: .fullMeal)
                },
                NoticeAction("Not now", kind: .quiet)
            ]
        ))
    }
}
