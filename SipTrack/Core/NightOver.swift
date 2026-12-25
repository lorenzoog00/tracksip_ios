//
//  NightOver.swift
//  SipTrack
//
//  The end of a night: which one just ended and how, what its "Night over" screen says,
//  and when each part of the animation plays. `NightOverContent` draws it.
//

import CoreGraphics
import Foundation

/// A night that just ended, waiting for its "Night over" screen.
nonisolated struct NightEnding: Codable, Equatable, Sendable {
    enum How: String, Codable, Sendable {
        /// End, on the phone, on the Watch or as the answer to "Still out?".
        case you
        /// Nothing logged for `IdleNight.endAfter`.
        case quiet
        /// On another phone.
        case elsewhere

        /// The buzz as it ends: only when the person ended it. The others arrive with a pull
        /// from the account, maybe under the launch logo, before "Night over" can show.
        var haptic: HapticPattern? { self == .you ? .success : nil }
    }

    let eventId: String
    let how: How

    private static let key = "siptrack.night-ending"

    /// The ending whose screen hasn't played yet. Kept on the phone, since a night can end
    /// in the background (the Watch) and the app be gone before anyone looks.
    static func unseen(in defaults: UserDefaults = .standard) -> NightEnding? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(NightEnding.self, from: $0) }
    }

    static func saveUnseen(_ ending: NightEnding?, in defaults: UserDefaults = .standard) {
        if let ending, let data = try? JSONEncoder().encode(ending) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

/// The animation, in seconds from its start: the glass drains, the moon redraws the night's
/// BAC, then "Night over" and the buttons.
nonisolated enum NightOverTiming {
    static let length = 3.7
    /// Where a night with nothing in the glass starts.
    static let skyStart = 1.45

    /// The glass, from its place on the night screen to the middle.
    static func glassMove(_ t: Double) -> Double { ease(span(t, 0.1, 0.7)) }
    static func number(_ t: Double) -> Double { 1 - span(t, 0.5, 0.75) }
    static func drain(_ t: Double) -> Double { ease(span(t, 0.65, 1.4)) }
    static func glass(_ t: Double) -> Double { 1 - span(t, 1.35, 1.65) }
    static func sky(_ t: Double) -> Double { span(t, skyStart, 1.75) }
    /// How far through the night the moon is.
    static func sweep(_ t: Double) -> Double { ease(span(t, 1.6, 3.0)) }
    static func title(_ t: Double) -> Double { span(t, 3.0, 3.3) }
    static func buttons(_ t: Double) -> Double { span(t, 3.3, 3.6) }

    static func span(_ value: Double, _ from: Double, _ to: Double) -> Double {
        min(1, max(0, (value - from) / (to - from)))
    }

    static func ease(_ x: Double) -> Double {
        x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2
    }

    /// Returns when the animation that started at `start` has played to its end.
    static func played(since start: Date) async {
        try? await Task.sleep(for: .seconds(max(0, length - Date().timeIntervalSince(start))))
    }
}

/// What the "Night over" screen says about one night.
struct NightOverSummary {
    /// The night as it stood at one point of it.
    struct Moment {
        let time: Date
        let bac: Double
        /// Drinks logged by then.
        let drinks: Int
        /// The highest BAC by then.
        let peak: Double
    }

    let eventId: String
    let how: NightEnding.How
    let path: BACPath
    let drinks: [(time: Date, count: Int)]
    let peak: Double
    let bacNow: Double
    /// The last drinks are still being absorbed.
    let isRising: Bool
    /// nil once sober.
    let soberAt: Date?
    private let now: Date

    init(how: NightEnding.How, review: NightReview, bacNow: Double, now: Date = .now) {
        eventId = review.event.id
        self.how = how
        path = review.path
        drinks = review.entries.map { (time: $0.timestamp, count: $0.quantity) }
        let highest = review.peak
        peak = highest?.bac ?? 0
        self.bacNow = bacNow > BACCalculator.bacFloor ? bacNow : 0
        self.now = now
        if bacNow > BACCalculator.bacFloor {
            isRising = highest.map { $0.date > now.addingTimeInterval(300) && $0.bac > bacNow + 0.002 } ?? false
            // The curve runs until the last of it is gone, drinks still being absorbed included.
            soberAt = review.timeline.last.flatMap { $0.date > now ? $0.date : nil }
        } else {
            isRising = false
            soberAt = nil
        }
    }

    var start: Date { path.start }
    var end: Date { path.end }
    var hasCurve: Bool { path.samples.contains { $0.bac > 0 } && end > start }

    /// What the glass holds before it drains: the BAC on the night screen, or the night's
    /// peak when it ended with nobody watching.
    var glassBAC: Double { how == .you ? bacNow : peak }

    /// The night at `fraction` of the way through, 0 its start and 1 its end.
    func moment(at fraction: Double) -> Moment {
        let through = min(1, max(0, fraction))
        let time = start.addingTimeInterval(end.timeIntervalSince(start) * through)
        let bac = BACCalculator.interpolatedBAC(at: time, sorted: path.samples)
        let soFar = path.samples.lazy.filter { $0.date <= time }.map(\.bac).max() ?? 0
        return Moment(
            time: time,
            bac: bac,
            drinks: drinks.reduce(0) { $1.time <= time || through >= 1 ? $0 + $1.count : $0 },
            // The whole night's, which can come after its end.
            peak: through >= 1 ? peak : max(bac, soFar)
        )
    }

    /// How far through the night `time` is.
    func fraction(of time: Date) -> Double {
        let length = end.timeIntervalSince(start)
        guard length > 0 else { return 1 }
        return min(1, max(0, time.timeIntervalSince(start) / length))
    }

    func point(_ moment: Moment, in size: CGSize) -> CGPoint {
        path.point(at: moment.time, bac: moment.bac, in: size, yMax: path.yMax(ceiling: nil))
    }

    /// Why it ended, when it wasn't the person who ended it here.
    var reason: String? {
        switch how {
        case .you:
            return nil
        case .quiet:
            let hours = Int(IdleNight.endAfter / 3600)
            return String(localized: "Nothing logged for \(hours) hours,\nso we ended it \(Self.when(end, now: now))")
        case .elsewhere:
            return String(localized: "Ended \(Self.when(end, now: now))")
        }
    }

    /// An emptied glass mustn't read as sober.
    var stillDrunk: String? {
        guard bacNow > 0 else { return nil }
        let level = BACFormat.text(bacNow)
        let now = isRising ? String(localized: "\(level) and still rising") : String(localized: "Still \(level)")
        guard let soberAt else { return now }
        return String(localized: "\(now) · sober around \(NightReview.time(soberAt))")
    }

    /// "at 1:20 AM", with the day once that could be another night's.
    static func when(_ date: Date, now: Date) -> String {
        let time = NightReview.time(date)
        let ago = now.timeIntervalSince(date)
        if ago < 20 * 3600 { return String(localized: "at \(time)") }
        if ago < 6 * 86_400 { return String(localized: "on \(date.formatted(.dateTime.weekday(.wide))) at \(time)") }
        return String(localized: "on \(date.formatted(.dateTime.month(.abbreviated).day())) at \(time)")
    }
}
