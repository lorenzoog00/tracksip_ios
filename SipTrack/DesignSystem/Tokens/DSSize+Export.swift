import SwiftUI

extension DSSize {
    /// The picture a night is shared as: a phone's screen, in points (`NightShareCard`).
    static let shareCard = CGSize(width: 390, height: 693)
    /// The width of the health report's page, and the margin round what is on it.
    static let reportPage: CGFloat = 820
    static let reportMargin: CGFloat = 48
    /// The night's video (`ReelPlan.canvas`): its big type, and the margins that keep its
    /// words clear of Instagram's own buttons.
    enum Reel {
        static let statement: CGFloat = 40, hero: CGFloat = 112, safeTop: CGFloat = 96, safeBottom: CGFloat = 128
    }
}

extension DSOpacity {
    /// How strongly a stage's colour washes the top of the shared picture.
    static let stageWash: Double = 0.3
}

extension DSColor {
    /// The health report is printed and sent on, so it is the one thing the app draws dark
    /// on light: ink on white paper, in a layout of its own.
    nonisolated enum Paper {
        static let page = Color(rgb: 0xFFFFFF)
        /// The bands across the top and the bottom of the page.
        static let band = Color(rgb: 0xF2F2F7)
        static let ink = Color(rgb: 0x1C1C1E)
        static let inkSecondary = Color(rgb: 0x636366)
        static let rule = Color(rgb: 0xD1D1D6)
        /// A peak over the driving limit: the app's amber, dark enough to read on white.
        static let alcohol = Color(rgb: 0xA86A00)
    }
}
