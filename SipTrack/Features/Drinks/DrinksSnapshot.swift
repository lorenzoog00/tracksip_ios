import Foundation

/// The pills above the drinks list.
enum DrinkFilter: CaseIterable, Hashable {
    case all, favorites, beer, wine, spirits, cocktail

    var title: String {
        switch self {
        case .all: "All"
        case .favorites: "Favorites"
        case .beer: "Beer"
        case .wine: "Wine"
        case .spirits: "Spirits"
        case .cocktail: "Cocktail"
        }
    }

    func matches(_ drink: DrinkType, isFavorite: Bool) -> Bool {
        switch self {
        case .all: true
        case .favorites: isFavorite
        case .beer: drink.drinkCategory == "beer"
        case .wine: drink.drinkCategory == "wine"
        case .spirits: drink.drinkCategory == "spirits" || drink.drinkCategory == "agave"
        case .cocktail: drink.drinkCategory == "cocktails"
        }
    }
}

/// One drink as the Drinks list shows it.
struct DrinkRowItem: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: String
    /// "5.0% · 355 ml · 153 cal"
    let detail: String
    let isFavorite: Bool
    /// A preset is reset to its default instead of deleted.
    let isPreset: Bool

    init(_ drink: DrinkType, isFavorite: Bool, showsCalories: Bool) {
        id = drink.id
        name = drink.name
        icon = drink.sfSymbol
        detail = DrinkFormat.detail(drink, showsCalories: showsCalories)
        self.isFavorite = isFavorite
        isPreset = drink.isPreset
    }

    /// The drinks `filter` lets through, in the catalog's order.
    static func rows(_ drinks: [DrinkType], filter: DrinkFilter, favorites: Set<String>,
                     showsCalories: Bool) -> [DrinkRowItem] {
        drinks.filter { filter.matches($0, isFavorite: favorites.contains($0.id)) }
            .map { DrinkRowItem($0, isFavorite: favorites.contains($0.id), showsCalories: showsCalories) }
    }
}

enum DrinkFormat {
    /// "5.0% · 355 ml", with " · 153 cal" while calories are shown.
    static func detail(_ drink: DrinkType, showsCalories: Bool) -> String {
        let pour = String(format: "%.1f%% · %d ml", drink.defaultAbv, Int(drink.defaultVolumeMl))
        return showsCalories ? pour + " · \(Int(drink.caloriesPerServing)) cal" : pour
    }
}
