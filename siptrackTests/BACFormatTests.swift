import SwiftUI
import Testing
@testable import siptrack

/// How a BAC is written, and the stages' colours (R1).
// @MainActor: see CeilingCrossingTests.
@MainActor
struct BACFormatTests {
    @Test func writesTwoDecimalsRoundedDown() {
        #expect(BACFormat.text(0, .glance) == "0.00")
        #expect(BACFormat.text(0.009, .glance) == "0.00")
        #expect(BACFormat.text(0.0351, .glance) == "0.03")
        #expect(BACFormat.text(0.049, .glance) == "0.04")
        #expect(BACFormat.text(0.0499, .glance) == "0.04")
        #expect(BACFormat.text(0.05, .glance) == "0.05")
        #expect(BACFormat.text(0.0999, .glance) == "0.09")
        // 0.29 * 100 is 28.999…: it still reads 0.29.
        #expect(BACFormat.text(0.29, .glance) == "0.29")
        #expect(BACFormat.text(0.35, .glance) == "0.35")
        #expect(BACFormat.text(0.5, .glance) == "0.50")
    }

    @Test func writesNothingSensibleAsZero() {
        #expect(BACFormat.text(-0.01, .glance) == "0.00")
        #expect(BACFormat.text(.nan, .glance) == "0.00")
        #expect(BACFormat.text(.infinity, .glance) == "0.00")
    }

    /// The night's level to three places, a limit to two, with or without the sign, and aloud.
    @Test func writesEachStyleWithAndWithoutTheSign() {
        #expect(BACFormat.text(0.0941) == "0.094")
        #expect(BACFormat.percent(0.0941) == "0.094%")
        #expect(BACFormat.spoken(0.0941) == "0.094 percent")
        #expect(BACFormat.text(0.08, .limit) == "0.08")
        #expect(BACFormat.percent(0.05, .limit) == "0.05%")
        #expect(BACFormat.percent(0, .limit) == "0.00%")
        #expect(BACFormat.percent(0.049, .glance) == "0.04%")
        #expect(BACFormat.spoken(0.035, .glance) == "0.03 percent")
        #expect(BACFormat.text(-0.0004) == "0.000")
        #expect(BACFormat.percent(.nan) == "0.000%")
    }

    /// The number never shows the next stage's bound before the stage changes.
    @Test func neverRunsAheadOfTheStage() {
        for stage in IntoxicationStage.all.dropFirst() {
            let justUnder = stage.minBAC - 0.0001
            let shown = Double(BACFormat.text(justUnder, .glance)) ?? -1
            #expect(shown < stage.minBAC, "\(stage.name)")
            #expect(IntoxicationStage.stage(for: shown).name == IntoxicationStage.stage(for: justUnder).name)
        }
    }

    @Test func everyStageHasItsOwnColour() {
        let colors = IntoxicationStage.all.map(\.color)
        #expect(colors.count == 7)
        for (index, color) in colors.enumerated() {
            for other in colors[(index + 1)...] {
                #expect(color != other)
            }
        }
    }

    @Test func soberIsNotLiveGreen() {
        #expect(IntoxicationStage.stage(for: 0).color != DSColor.success)
        #expect(IntoxicationStage.stage(for: 0).color == DSColor.Stage.sober)
    }

    /// The hex the Live Activity and the synced BAC history read: R1's, the same as the colour.
    @Test func stagesWriteTheirColourAsHex() {
        #expect(IntoxicationStage.stage(for: 0).colorHex == "#5EE0C8")
        #expect(IntoxicationStage.stage(for: 0.03).colorHex == "#FFD60A")
        #expect(IntoxicationStage.stage(for: 0.3).colorHex == "#E0245E")
        #expect(IntoxicationStage.stage(for: 0.36).colorHex == "#B71540")
        #expect(Set(IntoxicationStage.all.map(\.colorHex)).count == 7)
        #expect(DSColor.Stage.hex(0x00ABCD) == "#00ABCD")
    }

    @Test func onlyDangerTakesWhiteText() {
        for stage in IntoxicationStage.all {
            let expected = stage.name == "Danger" ? DSColor.Stage.onDanger : DSColor.Stage.onLight
            #expect(stage.onColor == expected, "\(stage.name)")
        }
        #expect(IntoxicationStage.stage(for: 0.36).name == "Danger")
        #expect(IntoxicationStage.stage(for: 0.05).name == "Tipsy")
        #expect(IntoxicationStage.stage(for: 0.049).name == "Buzzed")
    }
}
