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

/// The haptic engine's long buzz, for a drink held down, and getting the engine up before a
/// screen of buttons that buzz (`Haptics`). A screen in `Features/` reads this rather than
/// the singleton.
struct HapticEngine: Sendable {
    var prepare: @MainActor @Sendable () -> Void = { Haptics.shared.prepare() }
    var beginContinuous: @MainActor @Sendable (Float) -> Void = { Haptics.shared.beginContinuous(initialIntensity: $0) }
    var updateContinuous: @MainActor @Sendable (Float) -> Void = { Haptics.shared.updateContinuous(intensity: $0) }
    var endContinuous: @MainActor @Sendable () -> Void = { Haptics.shared.endContinuous() }
}

private nonisolated struct HapticEngineKey: EnvironmentKey {
    static let defaultValue = HapticEngine()
}

extension EnvironmentValues {
    nonisolated var hapticEngine: HapticEngine {
        get { self[HapticEngineKey.self] }
        set { self[HapticEngineKey.self] = newValue }
    }
}
