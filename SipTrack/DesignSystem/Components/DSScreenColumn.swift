import SwiftUI

extension View {
    /// The column a screen's content sits in, inside its `ScrollView`: the side margins, a
    /// little air under the bar (`top`), and room at the end above the tab bar.
    func dsScreenColumn(top: CGFloat = DSSpacing.xs) -> some View {
        padding(.horizontal, DSSpacing.m)
            .padding(.top, top)
            .padding(.bottom, DSSpacing.l)
    }
}
