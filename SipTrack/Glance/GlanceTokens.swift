import Foundation
import SwiftUI

/// How the Lock Screen card, the Dynamic Island and the Watch draw and word a night, the same
/// way the app does. Compiled by the app, the widget extension and the Watch app (the two
/// extensions take it through their exception sets in the project), so it imports nothing
/// else and uses no app type. `DSColor` takes its colours from here: one value each.
nonisolated enum Glance {
    static let background = Color(rgb: 0x000000)
    static let surface = Color(rgb: 0x1C1C1E)
    static let textPrimary = Color(rgb: 0xFFFFFF)
    static let textSecondary = Color(rgb: 0xEBEBF5, opacity: 0.62)
    /// Amber: the alcohol level, and something new not seen yet (the photo nudge).
    static let accent = Color(rgb: 0xF0A830)
    /// Live, and ahead on water.
    static let success = Color(rgb: 0x30D158)
    static let danger = Color(rgb: 0xFF453A)
    static let water = Color(rgb: 0x40AAFF)

    /// "0.084": the alcohol level to three places. The "%" is drawn apart, smaller.
    static func bac(_ bac: Double) -> String { String(format: "%.3f", bac) }

    /// "1 drink", "3 drinks".
    static func drinks(_ count: Int) -> String { count == 1 ? "1 drink" : "\(count) drinks" }

    /// Glasses of water minus drinks, the in-app Hydration stat: "+2", "0", "-1".
    static func hydration(_ balance: Int) -> String { balance > 0 ? "+\(balance)" : "\(balance)" }

    /// Red when behind, grey when even, green when ahead.
    static func hydrationColor(_ balance: Int) -> Color {
        if balance < 0 { return danger }
        return balance == 0 ? textSecondary : success
    }
}

extension Color {
    /// 0xRRGGBB in sRGB.
    nonisolated init(rgb: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((rgb >> 16) & 0xFF) / 255,
                  green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255,
                  opacity: opacity)
    }

    /// "#RGB", "#RRGGBB" or "#AARRGGBB", as the stages and the Live Activity carry their colours.
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:  (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:  (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:  (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default: (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(.sRGB,
                  red:     Double(r) / 255,
                  green:   Double(g) / 255,
                  blue:    Double(b) / 255,
                  opacity: Double(a) / 255)
    }
}
