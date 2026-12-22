import SwiftUI

extension View {
    /// The floating glass capsule of the tab bar and the controls that sit over a screen
    /// beside it (the activity bell): Liquid Glass where there is one, else the bar's
    /// material with a hairline and a soft shadow.
    func dsGlass() -> some View {
        modifier(DSGlass())
    }
}

private struct DSGlass: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular, in: .capsule)
        } else {
            content
                .background(Material.bar, in: Capsule())
                .overlay(Capsule().strokeBorder(DSColor.separator, lineWidth: DSSize.hairline))
                .shadow(color: Color.black.opacity(0.35), radius: 12, x: 0, y: 6)
        }
    }
}
