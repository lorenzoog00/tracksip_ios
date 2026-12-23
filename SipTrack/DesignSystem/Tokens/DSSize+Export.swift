import SwiftUI

extension DSSize {
    /// The width of the health report's page, and the margin round what is on it.
    static let reportPage: CGFloat = 820
    static let reportMargin: CGFloat = 48

    /// The recap's video (`ReelPlan.canvas`): the margins that keep its words clear of what
    /// Instagram lays over a Reel: the header on top, the caption, name and audio over the
    /// bottom 232 pt (about 35%), the buttons down the right 60 pt.
    /// How much a photo's fill behind it, when it is shown whole, is blurred (`NightPhotoFrame`).
    static let photoBackdropBlur: CGFloat = 28

    enum Reel {
        static let margins = EdgeInsets(top: 96, leading: 24, bottom: 232, trailing: 60)
    }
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
