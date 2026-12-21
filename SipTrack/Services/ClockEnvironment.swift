import SwiftUI

private nonisolated struct ClockKey: EnvironmentKey {
    static let defaultValue: any Clock<Duration> = ContinuousClock()
}

extension EnvironmentValues {
    /// What a screen waits on between two steps (a sheet finishing its dismissal, the next
    /// poll). A screen in `Features/` sleeps on this rather than `Task.sleep`, so a test can
    /// hand it a clock of its own.
    nonisolated var clock: any Clock<Duration> {
        get { self[ClockKey.self] }
        set { self[ClockKey.self] = newValue }
    }
}
