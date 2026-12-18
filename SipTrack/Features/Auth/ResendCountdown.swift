import Foundation

/// The lock on Resend, on "Check your email" and on "Enter the code": Firebase limits how
/// many emails go out, and every SMS is billed.
nonisolated enum ResendCountdown {
    static let delay: TimeInterval = 30

    /// Whole seconds until Resend unlocks at `readyAt`, rounded up; 0 once it has.
    static func seconds(until readyAt: Date, now: Date) -> Int {
        max(0, Int(readyAt.timeIntervalSince(now).rounded(.up)))
    }
}
