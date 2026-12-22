import Foundation

/// The continuous "pour" buzz for a held drink. It starts once the press has lasted
/// `holdDelay`, so a tap never begins it, then swells from `startIntensity` to
/// `peakIntensity`. It ends when the press ends, or `peakHold` after the swell tops out,
/// whichever comes first. It never plays the closing tap: a press also ends when the grid
/// takes the touch to scroll, and no drink is added then, so that tap belongs to the log
/// itself (`NightOperations.addDrink`).
@MainActor
final class PourBuzz {
    /// How long a finger must rest before the buzz starts. Shorter than this is a tap, and a
    /// tap should feel like a tap rather than a hum and then a tap.
    private static let holdDelay: Duration = .milliseconds(120)
    private static let startIntensity: Float = 0.25
    private static let peakIntensity: Float = 0.8
    /// 15 steps of 40 ms is the 0.6 s swell.
    private static let rampSteps = 15
    private static let rampStep: Duration = .milliseconds(40)
    /// The buzz bounds itself rather than trusting the press to end. If the press were ever
    /// left stuck (say, by the sizes menu taking the touch), the buzz would otherwise run to
    /// the engine's 20 s cap. This caps it at about a second: the swell plus this hold.
    private static let peakHold: Duration = .milliseconds(400)

    /// True from `beginContinuous` until the matching `endContinuous`, and the only gate on
    /// `end`. A buzz can be ended from three places (the release, the tile disappearing, the
    /// time bound) and this makes the first one to arrive the only one that acts. A tap that
    /// lands can move the tile to the quick picks, which tears it down with the release.
    private var isBuzzing = false

    /// One press, from touch-down: run in a task keyed to the press, so the press ending (or
    /// the tile going) cancels it, and a new press starts from the bottom.
    func pour(on engine: HapticEngine) async {
        try? await Task.sleep(for: Self.holdDelay)
        guard !Task.isCancelled else { return }
        isBuzzing = true
        engine.beginContinuous(Self.startIntensity)
        for step in 1...Self.rampSteps {
            try? await Task.sleep(for: Self.rampStep)
            // Cancelled while asleep, or in the gap before this line ran: the pour is over,
            // so it must not touch the player again.
            guard !Task.isCancelled else { return }
            let fraction = Float(step) / Float(Self.rampSteps)
            engine.updateContinuous(Self.startIntensity + (Self.peakIntensity - Self.startIntensity) * fraction)
        }
        try? await Task.sleep(for: Self.peakHold)
        guard !Task.isCancelled else { return }
        end(on: engine)
    }

    /// Idempotent. The flag is cleared before the engine is told, so a release that arrives
    /// after the time bound has already ended the buzz finds it clear and does nothing: one
    /// `endContinuous` per `beginContinuous`, never two.
    func end(on engine: HapticEngine) {
        guard isBuzzing else { return }
        isBuzzing = false
        engine.endContinuous()
    }
}
