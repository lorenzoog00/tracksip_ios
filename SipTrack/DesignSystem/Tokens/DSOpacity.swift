import SwiftUI

/// How a control shows that it is held down, or that it cannot be used.
nonisolated enum DSOpacity {
    static let pressed: Double = 0.7
    static let disabled: Double = 0.4
    /// The stage colours of a slider's track, before a value is picked and after.
    static let trackOff: Double = 0.18
    static let trackOn: Double = 0.32
    /// How much of the background covers a photo used as the colour behind a screen.
    static let scrim: Double = 0.76
    /// The colour under a night's curve, at its top; it is gone at the bottom.
    static let underCurve: Double = 0.28

    /// A disabled control does not also answer a press.
    static func control(isPressed: Bool, isEnabled: Bool) -> Double {
        guard isEnabled else { return disabled }
        return isPressed ? pressed : 1
    }
}
