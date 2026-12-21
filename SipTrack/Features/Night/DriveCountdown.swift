import Foundation

/// How long until the BAC is below the driving limit, in whole hours and minutes
/// (rounded down). The night screen's "Do not drive" banner and the Social hub card's
/// "Don't drive" row both read it, so the two never disagree.
nonisolated struct DriveCountdown: Equatable {
    let hours: Int
    let minutes: Int

    init(hoursRemaining: Double) {
        let h = Int(hoursRemaining)
        hours = h
        minutes = Int((hoursRemaining - Double(h)) * 60)
    }

    /// `bacLimit` is the driving threshold itself (`BACCalculator.drivingThreshold`).
    @MainActor
    init(bac: Double, bacLimit: Double, beta: Double) {
        self.init(hoursRemaining: BACCalculator.hoursToReduceBAC(from: bac, to: bacLimit, beta: beta))
    }

    /// "~1h 20m", or "~20m" under an hour.
    var compactText: String {
        hours > 0 ? "~\(hours)h \(minutes)m" : "~\(minutes)m"
    }

    /// "1 hour 20 minutes" for VoiceOver, which reads "1h 20m" letter by letter.
    var spokenText: String {
        let mins = minutes == 1 ? "1 minute" : "\(minutes) minutes"
        guard hours > 0 else { return mins }
        let hrs = hours == 1 ? "1 hour" : "\(hours) hours"
        return minutes == 0 ? hrs : "\(hrs) \(mins)"
    }
}
