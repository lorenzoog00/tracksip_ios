import Foundation
import Testing
@testable import siptrack

/// "Under the limit" and "sober" are read off the night's projected curve, so a drink still
/// being absorbed pushes them later instead of being missed.
struct DriveTimeTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let beta = 0.015

    private func curve(_ points: [(minutes: Double, bac: Double)]) -> [BACDataPoint] {
        points.map { BACDataPoint(date: now.addingTimeInterval($0.minutes * 60), bac: $0.bac) }
    }

    @Test func waitsForARisingLevelToPeakAndFall() {
        // Under the limit now, over it in half an hour, under again after two hours.
        let rising = curve([(0, 0.06), (30, 0.09), (60, 0.10), (120, 0.08), (180, 0.06)])
        let hours = BACCalculator.hoursUntilUnder(0.08, curve: rising, from: now, currentBAC: 0.06, beta: beta)
        #expect(abs(hours - 2) < 0.001)
        // The old reading, from the level now alone, said now.
        #expect(BACCalculator.hoursToReduceBAC(from: 0.06, to: 0.08, beta: beta) == 0)
    }

    @Test func crossesBetweenTwoPoints() {
        let falling = curve([(0, 0.10), (60, 0.06)])
        let hours = BACCalculator.hoursUntilUnder(0.08, curve: falling, from: now, currentBAC: 0.10, beta: beta)
        #expect(abs(hours - 0.5) < 0.001)
    }

    @Test func isZeroWhenTheLevelStaysUnder() {
        let low = curve([(0, 0.03), (30, 0.04), (90, 0.01)])
        #expect(BACCalculator.hoursUntilUnder(0.08, curve: low, from: now, currentBAC: 0.03, beta: beta) == 0)
    }

    @Test func fallsPastTheEndOfTheCurveAsTheModelDoes() {
        let short = curve([(0, 0.12), (30, 0.11)])
        let hours = BACCalculator.hoursUntilUnder(0.08, curve: short, from: now, currentBAC: 0.12, beta: beta)
        let expected = 0.5 + BACCalculator.hoursToReduceBAC(from: 0.11, to: 0.08, beta: beta)
        #expect(abs(hours - expected) < 0.001)
    }

    @Test func leavesOutThePastOfTheCurve() {
        let night = curve([(-60, 0.15), (0, 0.05), (60, 0.02)])
        #expect(BACCalculator.hoursUntilUnder(0.08, curve: night, from: now, currentBAC: 0.05, beta: beta) == 0)
    }
}
