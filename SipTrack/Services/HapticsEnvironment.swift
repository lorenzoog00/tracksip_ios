import SwiftUI

private nonisolated struct PlayHapticKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (HapticPattern) -> Void = { Haptics.shared.play($0) }
}

extension EnvironmentValues {
    /// Plays a haptic, as the person's settings allow (`Haptics`). A screen in `Features/`
    /// reads this rather than the singleton; a test can put a silent one in its place.
    nonisolated var playHaptic: @MainActor @Sendable (HapticPattern) -> Void {
        get { self[PlayHapticKey.self] }
        set { self[PlayHapticKey.self] = newValue }
    }
}
