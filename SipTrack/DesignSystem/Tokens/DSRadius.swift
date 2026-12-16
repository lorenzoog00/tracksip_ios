import SwiftUI

/// The corner radii. A fully round end is a `Capsule` or a `Circle`, never a number.
nonisolated enum DSRadius {
    /// Buttons, fields and other controls.
    static let control: CGFloat = 12
    /// Cards and list groups.
    static let card: CGFloat = 20
    /// A shape that sits inside a control or a row, one step of spacing in from its edge:
    /// the selected segment, a row's icon tile. Derived, so the two corners stay concentric.
    static let inner: CGFloat = control - DSSpacing.xxs
}
