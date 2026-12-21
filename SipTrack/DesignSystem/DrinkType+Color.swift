import SwiftUI

/// A drink's colour in the picker and the glass: its own when it has one (a swatch of the
/// drink form), else its icon's. Here, not in `Models/`, so the model stays free of SwiftUI.
extension DrinkType {
    var color: Color {
        if let colorHex, let own = Self.color(hex: colorHex) { return own }
        switch icon {
        case "beer-outline", "beer":  return DSColor.Drink.beer
        case "wine":                  return DSColor.Drink.redWine
        case "wine-sharp":            return DSColor.Drink.whiteWine
        case "champagne", "sparkles": return DSColor.Drink.sparkling
        default:                      return DSColor.accent
        }
    }

    /// A drink's stored colour, "#RRGGBB"; nil when it is not one.
    static func color(hex: String) -> Color? {
        DSAvatarFill(hex: hex).map { Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue) }
    }
}
