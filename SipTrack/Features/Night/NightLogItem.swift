import Foundation

/// One thing logged tonight: a drink, a glass of water or food.
enum NightLogItem: Identifiable {
    case drink(DrinkEntry)
    case water(WaterEntry)
    case food(FoodEntry)

    var id: String {
        switch self {
        case .drink(let entry): "d\(entry.id)"
        case .water(let entry): "w\(entry.id)"
        case .food(let entry):  "f\(entry.id)"
        }
    }

    var timestamp: Date {
        switch self {
        case .drink(let entry): entry.timestamp
        case .water(let entry): entry.timestamp
        case .food(let entry):  entry.timestamp
        }
    }

    /// "Beer", "Water", "Snack": what a toast calls it.
    func name(among drinkTypes: [DrinkType]) -> String {
        switch self {
        case .drink(let entry): drinkTypes.first { $0.id == entry.drinkTypeId }?.name ?? String(localized: "Drink")
        case .water: String(localized: "Water")
        case .food(let entry): entry.type.displayName
        }
    }
}
