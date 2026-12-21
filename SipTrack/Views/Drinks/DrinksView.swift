import SwiftUI

/// Hands the Drinks screen what only AppState holds so far: the profile's favourites and its
/// calories switch.
struct DrinksView: View {
    var highlightsCalories = false
    @EnvironmentObject var appState: AppState

    var body: some View {
        DrinksScreen(favorites: Set(appState.userProfile.favoriteDrinkIds), showsCalories: appState.showsCalories,
                     highlightsCalories: highlightsCalories, onFavorite: { appState.toggleFavoriteDrink(id: $0) })
    }
}

/// The drink form opened from a night, with the profile's calories switch.
struct EditDrinkView: View {
    let existing: DrinkType?
    var suggestedName = ""
    var onSave: (DrinkType) -> Void = { _ in }
    @EnvironmentObject var appState: AppState

    var body: some View {
        DrinkFormScreen(existing: existing, showsCalories: appState.showsCalories,
                        suggestedName: suggestedName, onSave: onSave)
    }
}
