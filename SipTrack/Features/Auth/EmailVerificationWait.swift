import Foundation

/// What a tap on "Check your email" (`EmailVerificationView`) waits for, here so it is tested.
/// A cancelled task stops waiting at once; the caller decides what that means.
nonisolated enum EmailVerificationWait {
    /// A check or Resend still out is given up to 10 s to land: 50 looks, 200 ms apart.
    private static let landingLooks = 50
    private static let landingInterval: Duration = .milliseconds(200)

    /// Returns once `busy` is false, or after the last look: false if it never landed.
    @MainActor
    @discardableResult
    static func untilLanded(on clock: any Clock<Duration>, _ busy: () -> Bool) async -> Bool {
        for _ in 0..<landingLooks where busy() {
            try? await clock.sleep(for: landingInterval)
        }
        return !busy()
    }
}
