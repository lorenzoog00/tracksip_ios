import SwiftUI
import Testing
@testable import siptrack

/// The friendly BAC and the stages' colours (R1).
// @MainActor: see CeilingCrossingTests.
@MainActor
struct BACTextTests {
    @Test func writesTwoDecimalsRoundedDown() {
        #expect(BACText.friendly(0) == "0.00")
        #expect(BACText.friendly(0.009) == "0.00")
        #expect(BACText.friendly(0.0351) == "0.03")
        #expect(BACText.friendly(0.049) == "0.04")
        #expect(BACText.friendly(0.0499) == "0.04")
        #expect(BACText.friendly(0.05) == "0.05")
        #expect(BACText.friendly(0.0999) == "0.09")
        // 0.29 * 100 is 28.999…: it still reads 0.29.
        #expect(BACText.friendly(0.29) == "0.29")
        #expect(BACText.friendly(0.35) == "0.35")
        #expect(BACText.friendly(0.5) == "0.50")
    }

    @Test func writesNothingSensibleAsZero() {
        #expect(BACText.friendly(-0.01) == "0.00")
        #expect(BACText.friendly(.nan) == "0.00")
        #expect(BACText.friendly(.infinity) == "0.00")
    }

    /// The number never shows the next stage's bound before the stage changes.
    @Test func neverRunsAheadOfTheStage() {
        for stage in IntoxicationStage.all.dropFirst() {
            let justUnder = stage.minBAC - 0.0001
            let shown = Double(BACText.friendly(justUnder)) ?? -1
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
