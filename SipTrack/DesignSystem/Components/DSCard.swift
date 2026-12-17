import SwiftUI

extension View {
    /// A block that stands on its own (a notice, a number with its chart): its content inset
    /// by `DSSpacing.m`, as wide as the column, on the surface in the card's rounded shape.
    /// Rows go in a `DSListGroup` instead, numbers in a `DSStatGrid`.
    func dsCard() -> some View {
        padding(DSSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    /// The column a screen's content sits in, inside its `ScrollView`: the side margins, a
    /// little air under the bar (`top`), and room at the end above the tab bar.
    func dsScreenColumn(top: CGFloat = DSSpacing.xs) -> some View {
        padding(.horizontal, DSSpacing.m)
            .padding(.top, top)
            .padding(.bottom, DSSpacing.l)
    }
}
