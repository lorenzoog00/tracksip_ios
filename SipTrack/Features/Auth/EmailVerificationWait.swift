import Foundation

/// The waits of "Check your email" (`EmailVerificationView`), here rather than in the view,
/// so the screen owns no clock. A cancelled task stops waiting at once; the caller decides
/// what that means.
nonisolated enum EmailVerificationWait {
    /// A check or Resend still out is given up to 10 s to land: 50 looks, 200 ms apart.
    private static let landingLooks = 50
    private static let landingInterval: Duration = .milliseconds(200)

    /// Returns once `busy` is false, or after the last look.
    @MainActor
    static func untilLanded(_ busy: () -> Bool) async {
        for _ in 0..<landingLooks where busy() {
            try? await Task.sleep(for: landingInterval)
        }
    }

    /// The pause before the next quiet check.
    @MainActor
    static func pause(_ interval: Duration) async {
        try? await Task.sleep(for: interval)
    }
}
