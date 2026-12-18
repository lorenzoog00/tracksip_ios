import SwiftUI
import Testing
@testable import siptrack

/// How much of the night ring is filled: seven equal segments, closed at Danger.
// @MainActor: see CeilingCrossingTests.
@MainActor
struct NightRingTests {
    private static func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.000_001 }

    @Test func eachStageStartsItsOwnSeventh() {
        let boundaries: [(bac: Double, fill: Double)] = [
            (0.0, 0),
            (0.02, 1.0 / 7),
            (0.05, 2.0 / 7),
            (0.08, 3.0 / 7),
            (0.15, 4.0 / 7),
            (0.25, 5.0 / 7),
            (0.35, 1),
            (0.5, 1),
        ]
        for boundary in boundaries {
            #expect(Self.near(IntoxicationStage.ringFill(for: boundary.bac), boundary.fill), "\(boundary.bac)")
        }
    }

    @Test func theCurrentSegmentFillsThroughItsRange() {
        // Halfway through each stage below Danger is halfway through its seventh.
        for (index, stage) in IntoxicationStage.all.dropLast().enumerated() {
            let middle = (stage.minBAC + stage.maxBAC) / 2
            #expect(Self.near(IntoxicationStage.ringFill(for: middle), (Double(index) + 0.5) / 7), "\(stage.name)")
        }
        // 0.04 is two thirds through Buzzed.
        #expect(Self.near(IntoxicationStage.ringFill(for: 0.04), (1 + 2.0 / 3) / 7))
    }

    @Test func closesOnlyAtDanger() {
        #expect(IntoxicationStage.ringFill(for: 0.3499) < 1)
        #expect(IntoxicationStage.ringFill(for: 0.35) == 1)
        #expect(IntoxicationStage.ringFill(for: 0.9) == 1)
    }

    @Test func neverGoesBackAsTheBACRises() {
        var last = -1.0
        for step in 0...500 {
            let fill = IntoxicationStage.ringFill(for: Double(step) / 1000)
            #expect(fill >= last)
            last = fill
        }
    }

    @Test func emptyWhenSoberOrUnknown() {
        #expect(IntoxicationStage.ringFill(for: 0) == 0)
        #expect(IntoxicationStage.ringFill(for: -0.01) == 0)
        #expect(IntoxicationStage.ringFill(for: .nan) == 0)
    }

    /// The sizes from the spec: Social reuses the ring at the stamp's.
    @Test func ringSizes() {
        let stamp = BACRing.Size.stamp
        #expect(stamp.diameter == 78 && stamp.lineWidth == 7 && stamp.numberSize == 21)
        #expect(stamp.onDisc && !stamp.showsLabel)
        #expect(BACRing.Size.night(230).lineWidth == 16)
        #expect(BACRing.Size.night(NightRing.accessibilityDiameter).lineWidth == 20)
    }

    @Test func oneSegmentAStage() {
        #expect(NightRingSegments.count == IntoxicationStage.all.count)
    }

    /// The driving tick lands where the fill would end, inside the segment, not in a gap.
    @Test func theLimitTickSitsOnItsSegment() {
        let gap = NightRingSegments.halfGap(lineWidth: 16, radius: 107)
        #expect(gap > 2.4 / 360)
        #expect(Self.near(NightRingSegments.position(of: 0, halfGap: gap), gap))
        // 0.05 starts Tipsy, the third segment.
        let tipsy = NightRingSegments.position(of: IntoxicationStage.ringFill(for: 0.05), halfGap: gap)
        #expect(Self.near(tipsy, 2.0 / 7 + gap))
        // 0.08 starts Impaired.
        let impaired = NightRingSegments.position(of: IntoxicationStage.ringFill(for: 0.08), halfGap: gap)
        #expect(Self.near(impaired, 3.0 / 7 + gap))
        #expect(NightRingSegments.position(of: 1, halfGap: gap) <= 1 - gap + 0.000_001)
    }

    @Test func segmentsSplitTheFill() {
        // At 0.04: Sober full, Buzzed two thirds, the rest empty.
        let fill = IntoxicationStage.ringFill(for: 0.04)
        #expect(Self.near(NightRingSegments.filled(fill, segment: 0), 1))
        #expect(Self.near(NightRingSegments.filled(fill, segment: 1), 2.0 / 3))
        #expect(NightRingSegments.filled(fill, segment: 2) == 0)
        #expect(NightRingSegments.filled(1, segment: 6) == 1)
    }
}
