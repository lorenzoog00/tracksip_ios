import SwiftUI

/// How a control shows that it is held down, or that it cannot be used.
nonisolated enum DSOpacity {
    static let pressed: Double = 0.7
    static let disabled: Double = 0.4

    /// A disabled control does not also answer a press.
    static func control(isPressed: Bool, isEnabled: Bool) -> Double {
        guard isEnabled else { return disabled }
        return isPressed ? pressed : 1
    }
}
