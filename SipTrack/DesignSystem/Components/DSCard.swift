import SwiftUI

extension View {
    /// A block of content on its own rounded surface, inset like a list group's rows.
    func dsCard() -> some View {
        padding(DSSpacing.m)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    /// The room round what a row of a list group, a button or a bar holds, so their text
    /// lines up from one to the next.
    func dsInset() -> some View {
        padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.s)
    }
}
