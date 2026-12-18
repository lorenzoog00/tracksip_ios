import SwiftUI

extension View {
    /// A block of content on its own rounded surface, inset like a list group's rows.
    func dsCard() -> some View {
        padding(DSSpacing.m)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }
}
