import Foundation
import Testing
@testable import siptrack

/// Night reports and recovery brief as the server wrote them before Coach (`functions/prompts.js`
/// and the earlier prompts), for the tests and the screenshot of the page that shows them.
enum OldReportSamples {
    /// The last kind: the alcohol log the server worked out, then the model's paragraphs.
    static let nightReport = """
        ALCOHOL LOGGED: Your log contains 42 g of pure alcohol, equivalent to 3 U.S. standard drinks. \
        The largest entry was 2 × 330 mL of Beer at 5% ABV (1.9 standard drinks).

        TONIGHT: You peaked around 0.061% at 11:40 PM, mostly from the two beers.

        TOMORROW: Start with water and a real breakfast before coffee.

        NEXT TIME: Alternate each beer with a glass of water.
        """
    /// Before the alcohol log, on a night that stayed under the goal.
    static let solidNightReport = """
        GREAT CALL: You stayed under your goal all night.

        KEEP IT UP: Two waters between drinks kept your peak low.
        """
    /// The last kind of brief: one paragraph without a heading, here with a time in it.
    static let recoveryBrief = "Your peak of 0.061% at 11:40 PM was moderate: sleep in, then eat something salty."
    /// The first kind of brief.
    static let labeledRecoveryBrief = """
        RECOVERY PROTOCOL: Sleep until you wake on your own.

        HYDRATION TIP: Two glasses of water before noon.
        """

    static func night(report: String?) -> NightEvent {
        let start = Date(timeIntervalSince1970: 1_796_500_000)
        return NightEvent(id: "friday", userId: "old-report-user", name: "Friday", startTime: start,
                          endTime: start.addingTimeInterval(5 * 3600), drivingMode: false, bacLimit: nil,
                          notes: nil, aiReport: report, createdAt: start)
    }

    static func brief(_ report: String?) -> NightRecovery {
        NightRecovery(id: "friday", severity: .moderate, report: report, createdAt: Date(timeIntervalSince1970: 0))
    }
}

/// A night's report and recovery brief from before Coach, read by the Coach's parser and shown
/// as a Coach report.
@MainActor
struct OldNightReportTests {
    @Test func aNightReportLeadsWithItsAlcoholLogAndKeepsEveryParagraph() {
        let item = OldNightReport.item(night: OldReportSamples.night(report: OldReportSamples.nightReport),
                                       brief: OldReportSamples.brief(OldReportSamples.recoveryBrief),
                                       showsCalories: true)
        #expect(item.status == .ready)
        #expect(item.headline == "Your log contains 42 g of pure alcohol, equivalent to 3 U.S. standard drinks.")
        #expect(item.summary == "The largest entry was 2 × 330 mL of Beer at 5% ABV (1.9 standard drinks).")
        #expect(item.sections.map(\.title) == ["Tonight", "Tomorrow", "Next time", "Recovery"])
        #expect(item.sections.first?.body == "You peaked around 0.061% at 11:40 PM, mostly from the two beers.")
        // The brief's colons are in its sentence, not a heading: it stays whole.
        #expect(item.sections.last?.body == OldReportSamples.recoveryBrief)
    }

    @Test func aReportFromBeforeTheAlcoholLogLeadsWithItsFirstParagraph() {
        let item = OldNightReport.item(night: OldReportSamples.night(report: OldReportSamples.solidNightReport),
                                       brief: nil, showsCalories: true)
        #expect(item.headline == "You stayed under your goal all night.")
        #expect(item.summary == nil)
        #expect(item.sections.map(\.title) == ["Physiology"])
    }

    @Test func aBriefAloneShowsItsRecoveryAndHydration() {
        let item = OldNightReport.item(night: OldReportSamples.night(report: nil),
                                       brief: OldReportSamples.brief(OldReportSamples.labeledRecoveryBrief),
                                       showsCalories: true)
        #expect(item.headline == "Sleep until you wake on your own.")
        #expect(item.sections.map(\.title) == ["Hydration"])
        #expect(item.sections.first?.body == "Two glasses of water before noon.")
    }

    @Test func aBriefTheServerHasNotWrittenReadsAsBeingWritten() {
        let item = OldNightReport.item(night: OldReportSamples.night(report: nil),
                                       brief: OldReportSamples.brief(nil), showsCalories: true)
        #expect(item.status == .writing)
        #expect(item.headline == nil)
        #expect(item.sections.isEmpty)
    }

    @Test func caloriesTurnedOffTakeTheirSentencesAway() {
        let report = "TONIGHT: Four beers. That's 640 calories.\n\nNEXT TIME: Water between rounds."
        let item = OldNightReport.item(night: OldReportSamples.night(report: report), brief: nil,
                                       showsCalories: false)
        #expect(item.headline == "Four beers.")
        #expect(item.sections.map(\.body) == ["Water between rounds."])
    }

    @Test func itIsTitledWithTheNight() {
        let night = OldReportSamples.night(report: OldReportSamples.nightReport)
        let item = OldNightReport.item(night: night, brief: nil, showsCalories: true)
        #expect(item.id == "friday")
        #expect(item.period == CoachFormat.nightTitle("Friday", start: night.startTime))
        #expect(item.nights.isEmpty)
        #expect(!item.canCancel)
    }
}

/// The one parser every report goes through: Coach's headings and the old ones.
@MainActor
struct CoachReportParserTests {
    @Test func readsEveryOldHeading() {
        let text = ["ALCOHOL LOGGED", "TONIGHT", "TOMORROW", "NEXT TIME", "GREAT CALL", "IT COUNTS",
                    "KEEP IT UP", "BODY RESET", "RECOVERY", "HYDRATION"]
            .map { "\($0): Text." }.joined(separator: "\n\n")
        #expect(CoachReportParser.parse(text).map(\.kind) == [
            .alcohol, .tonight, .tomorrow, .nextTime, .nextTime, .nextTime,
            .physiology, .physiology, .recovery, .hydration,
        ])
    }

    @Test func aHeadingIsInCapitals() {
        let sections = CoachReportParser.parse("THE WEEK: Quiet.\n\nYou left at 1:30, early.")
        #expect(sections == [ParsedSection(kind: .unknown, body: "Quiet."),
                             ParsedSection(kind: .unknown, body: "You left at 1:30, early.")])
    }

    @Test func coachHeadingsStillComeFirst() {
        let sections = CoachReportParser.parse("OVERALL SYNTHESIS: Steady.\n\nHEALTH CONTEXT: Fine.")
        #expect(sections.map(\.kind) == [.overall, .medical])
    }
}
