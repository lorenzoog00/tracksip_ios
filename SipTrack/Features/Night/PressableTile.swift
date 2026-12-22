import SwiftUI

/// Press feedback that does not block scrolling: the scale and the pour buzz both follow
/// `isPressed`. It is driven by the button itself, so SwiftUI drops it the moment the grid
/// starts to scroll. A `DragGesture(minimumDistance: 0)` fired on touch-down instead, and
/// fought the scroll.
struct PressableTile: ButtonStyle {
    private static let pressedScale = 0.93

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? Self.pressedScale : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.65), value: configuration.isPressed)
            .modifier(PourHaptic(isPressed: configuration.isPressed))
    }
}

/// Plays `PourBuzz` while the tile is held. A `ButtonStyle` cannot hold state, so it lives
/// here, and the pour is a `.task(id:)` so that SwiftUI owns its lifetime.
private struct PourHaptic: ViewModifier {
    let isPressed: Bool
    @Environment(\.hapticEngine) private var engine
    @State private var buzz = PourBuzz()

    func body(content: Content) -> some View {
        content
            .onChange(of: isPressed) { _, pressed in
                if !pressed { buzz.end(on: engine) }
            }
            .task(id: isPressed) {
                guard isPressed else { return }
                await buzz.pour(on: engine)
            }
            .onDisappear { buzz.end(on: engine) }
    }
}
