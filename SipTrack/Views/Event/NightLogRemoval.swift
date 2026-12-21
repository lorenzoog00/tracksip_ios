import Foundation

/// Takes one thing out of a night, with a few seconds to bring it back: the night screen's
/// swipe and "How am I going?" both remove through here.
@MainActor
enum NightLogRemoval {
    static func remove(_ item: NightLogItem, from state: AppState) {
        let name: String
        let undo: () -> Void
        switch item {
        case .drink(let entry):
            name = state.allDrinkTypes.first { $0.id == entry.drinkTypeId }?.name ?? "Drink"
            state.deleteEntry(entry.id)
            undo = { state.restoreEntry(entry) }
        case .water(let entry):
            name = "Water"
            state.deleteWaterEntry(entry.id)
            undo = { state.restoreWaterEntry(entry) }
        case .food(let entry):
            name = entry.type.displayName
            state.deleteFoodEntry(entry.id)
            undo = { state.restoreFoodEntry(entry) }
        }
        Haptics.shared.play(.light)
        ToastCenter.shared.show(Toast(
            icon: "trash",
            tone: .danger,
            message: "\(name) removed",
            action: ToastAction("Undo", handler: undo)
        ))
    }
}
