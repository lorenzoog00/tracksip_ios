import SwiftUI

/// A light press: dims and shrinks a touch in its first frame and eases back when let go
/// (`DSMotion.press`), without the shrink under Reduce Motion. The live night pill, the
/// activity bell and the night camera; the tab bar's centre button copies it.
struct HubCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(configuration.isPressed ? nil : DSMotion.press, value: configuration.isPressed)
    }
}
