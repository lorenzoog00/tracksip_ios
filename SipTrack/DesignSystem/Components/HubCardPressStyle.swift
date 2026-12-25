import SwiftUI

/// A card or pill under a finger: dimmer and a touch smaller in its first frame, eased back
/// when let go (`DSMotion.press`). It does not shrink under Reduce Motion.
struct DSPressEffect: ViewModifier {
    let isPressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // Only these two: what the tap changes inside the control does not ride along.
        content.animation(DSMotion.press(isPressed)) {
            $0.opacity(isPressed ? 0.8 : 1).scaleEffect(isPressed && !reduceMotion ? 0.96 : 1)
        }
    }
}

/// `DSPressEffect` for a button: the live night pill, the activity bell, the night camera.
struct HubCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(DSPressEffect(isPressed: configuration.isPressed))
    }
}
