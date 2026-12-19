import SwiftUI

/// A drink's colour in the picker and the glass: its own when it has one, else its icon's.
/// Here, not in `Models/`, so the model stays free of SwiftUI; the Watch does not use it.
extension DrinkType {
    var color: Color {
        if let hex = colorHex { return Color(hex: hex) }
        switch icon {
        case "beer-outline", "beer":  return Color(hex: "#F0A830")
        case "wine":                  return Color(hex: "#C0392B")
        case "wine-sharp":            return Color(hex: "#ECF0F1")
        case "champagne", "sparkles": return Color(hex: "#F1C40F")
        default:                      return AppColors.accent
        }
    }
}
