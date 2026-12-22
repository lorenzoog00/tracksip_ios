import SwiftUI

/// The ring round the control a Getting Started link opened, until the person uses it.
/// In the amber of something new, like the guide's own hint beside it.
extension View {
    func guideHighlight(_ isHighlighted: Bool, radius: CGFloat = 10) -> some View {
        overlay {
            if isHighlighted {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(DSColor.accent, lineWidth: 2)
                    .padding(-DSSpacing.xxs)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
