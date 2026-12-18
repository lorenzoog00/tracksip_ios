import SwiftUI

/// Connects the Drinks screen to app state: the catalog and its favourites, and what the
/// rows open (the drink form, the Delete or Reset question).
struct DrinksView: View {
    var highlightsCalories = false
    @EnvironmentObject var appState: AppState
    @State private var editingDrink: DrinkType? = nil
    @State private var showCreate = false
    @State private var filter: DrinkFilter = .all
    @State private var deleteConfirm: DrinkType? = nil

    var body: some View {
        DrinksContent(
            rows: DrinkRowItem.rows(appState.allDrinkTypes, filter: filter,
                                    favorites: Set(appState.userProfile.favoriteDrinkIds),
                                    showsCalories: appState.showsCalories),
            filter: $filter,
            highlightsCalories: highlightsCalories,
            actions: DrinksActions(
                edit: { id in editingDrink = drink(id) },
                favorite: { appState.toggleFavoriteDrink(id: $0) },
                delete: { deleteConfirm = drink($0) },
                create: { showCreate = true }
            )
        )
        .sheet(item: $editingDrink) { EditDrinkView(existing: $0, highlightsCalories: highlightsCalories) }
        .sheet(isPresented: $showCreate) { EditDrinkView(existing: nil, highlightsCalories: highlightsCalories) }
        // Asked once the long-press menu that offered Delete has gone.
        .onChange(of: deleteConfirm?.id) { _, id in
            guard id != nil, let drink = deleteConfirm else { return }
            deleteConfirm = nil
            confirmDelete(drink)
        }
    }

    private func drink(_ id: String) -> DrinkType? {
        appState.allDrinkTypes.first { $0.id == id }
    }

    private func confirmDelete(_ drink: DrinkType) {
        let resetting = drink.isPreset
        NoticeCenter.shared.show(Notice(
            icon: resetting ? "arrow.counterclockwise" : "trash.fill",
            tone: .danger,
            title: resetting ? "Reset \(drink.name)?" : "Delete \(drink.name)?",
            message: resetting
                ? "Your changes to this preset go back to the original."
                : "It comes off your list. Nights you already logged keep it.",
            actions: [
                NoticeAction(resetting ? "Reset to default" : "Delete", kind: .destructive) {
                    appState.deleteDrinkType(drink.id)
                },
                NoticeAction("Cancel", kind: .quiet)
            ]
        ))
    }
}
