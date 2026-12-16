import SwiftUI

/// The 44 pt touch target of a control that draws smaller than that.
nonisolated enum DSTouchTarget {
    /// How far past each of two opposite edges a control `side` points across takes touches.
    /// Nothing for a control already as large as the target.
    static func outset(forSide side: CGFloat) -> CGFloat {
        max(0, (DSSize.touchTarget - side) / 2)
    }
}

extension View {
    /// Takes touches out to the 44 pt minimum round a control that draws `width` by `height`,
    /// without changing its layout: a 30 pt pill still makes its row no taller. Leave an
    /// axis out where the control is already large enough along it.
    func dsTouchTarget(width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
        let horizontal = width.map { DSTouchTarget.outset(forSide: $0) } ?? 0
        let vertical = height.map { DSTouchTarget.outset(forSide: $0) } ?? 0
        return self
            .padding(.horizontal, horizontal)
            .padding(.vertical, vertical)
            .contentShape(Rectangle())
            .padding(.horizontal, -horizontal)
            .padding(.vertical, -vertical)
    }
}
