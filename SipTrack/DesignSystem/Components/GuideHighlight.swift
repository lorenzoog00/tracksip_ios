import SwiftUI

/// The ring round the control a Getting Started link opened, until the person uses it.
/// Its light gold has no `DSColor` yet: it moves to one when `AppColors` goes (B12).
extension View {
    func guideHighlight(_ isHighlighted: Bool, radius: CGFloat = 10) -> some View {
        overlay {
            if isHighlighted {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(AppColors.accentWarm, lineWidth: 2)
                    .padding(-DSSpacing.xxs)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
