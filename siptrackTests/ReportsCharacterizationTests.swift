import Foundation
import Testing
@testable import siptrack

/// What the night report, the recovery brief and the morning plan do today, read through the
/// app's state, before they move to their own store: the check-in's recap, which card a
/// night's summary shows, which night the Home card is for, and what is never asked of the
/// server while the AI switch is off.
@Suite(.serialized)
@MainActor
struct ReportsCharacterizationTests {
    private static let user = "reports-characterization-user"

    private func night(_ id: String, report: String? = nil) -> NightEvent {
        let start = Date().addingTimeInterval(-40 * 3600)
        return NightEvent(id: id, userId: Self.user, name: nil, startTime: start,
                          endTime: Date().addingTimeInterval(-36 * 3600), drivingMode: false,
                          bacLimit: nil, notes: nil, aiReport: report, createdAt: start)
    }

    private func beers(on eventId: String, _ quantity: Int) -> DrinkEntry {
        DrinkEntry(id: "beer-\(eventId)", eventId: eventId, drinkTypeId: "beer",
                   timestamp: Date().addingTimeInterval(-39 * 3600), quantity: quantity, comment: nil,
                   volumeOverrideMl: nil, abvOverride: nil)
    }

    private func plan(for id: String) -> MorningRecord {
        MorningRecord(id: id, symptoms: [.headache], severity: "heavy",
                      safety: PlanSafety(dontDrive: true, medicalHelp: false), plan: .sample,
                      createdAt: Date(timeIntervalSince1970: 1_795_161_600))
    }

    private func brief(for id: String, report: String? = nil) -> NightRecovery {
        NightRecovery(id: id, severity: .moderate, report: report, createdAt: Date())
    }

    /// A signed-in account with only these nights, its AI switch off, nothing planned.
    private func app(nights: [NightEvent], drinks: [DrinkEntry] = [], waters: [WaterEntry] = []) -> AppState {
        let state = AppState()
        state.currentUserId = Self.user
        state.events = nights
        state.entries = drinks
        state.waterEntries = waters
        state.foodEntries = []
        state.customDrinkTypes = []
        var profile = UserProfile()
        profile.aiReportsEnabled = false
        state.userProfile = profile
        state.reports.morningPlans = [:]
        state.reports.nightRecoveries = []
        state.reports.failedReportEventIds = []
        state.reports.failedRecoveryEventIds = []
        return state
    }

    @Test func theRecapCountsTheDrinksNamesTheTopOneAndCountsTheWater() throws {
        let friday = night("friday")
        let water = WaterEntry(id: "water-friday", eventId: "friday",
                               timestamp: Date().addingTimeInterval(-38 * 3600), volumeMl: 250)
        let drinks = [beers(on: "friday", 3)]
        let state = app(nights: [friday], drinks: drinks, waters: [water])
        let top = try #require(MorningPlanDisplay.topDrinkName(entries: drinks, drinkTypes: DrinkType.presets))
        let ended = try #require(friday.endTime).formatted(date: .omitted, time: .shortened)

        #expect(state.reports.morningRecap(for: friday) == "3 drinks · mostly \(top) · ended \(ended) · 1 water")
    }

    @Test func anOldReportWinsThenThePlanAndAnUnknownNightShowsNothing() {
        let state = app(nights: [night("reported", report: "Old report"), night("briefed"), night("planned")])
        state.reports.nightRecoveries = [brief(for: "briefed", report: "Old brief")]
        state.reports.morningPlans = ["planned": plan(for: "planned"), "reported": plan(for: "reported")]

        #expect(state.reports.morningSummaryRow(eventId: "reported") == .oldReport)
        #expect(state.reports.morningSummaryRow(eventId: "briefed") == .oldReport)
        #expect(state.reports.morningSummaryRow(eventId: "planned") == .plan)
        #expect(state.reports.morningSummaryRow(eventId: "gone") == .hidden)
    }

    @Test func theHomeCardSkipsANightThatHasAnOldBrief() {
        let state = app(nights: [night("friday")], drinks: [beers(on: "friday", 2)])
        #expect(state.reports.morningCheckInEventId() == "friday")
        #expect(state.reports.morningSummaryRow(eventId: "friday") == .checkIn)

        state.reports.nightRecoveries = [brief(for: "friday")]
        #expect(state.reports.morningCheckInEventId() == nil)
    }

    @Test func retryingABriefDropsItsPendingOneAndAsksNothingWhileAIIsOff() {
        let state = app(nights: [night("friday"), night("saturday")], drinks: [beers(on: "friday", 2)])
        state.reports.nightRecoveries = [brief(for: "friday"), brief(for: "saturday", report: "Done")]
        state.reports.failedRecoveryEventIds = ["friday"]

        state.reports.retryRecoveryBrief(eventId: "friday")

        #expect(state.reports.nightRecoveries.map(\.id) == ["saturday"])
        #expect(state.reports.failedRecoveryEventIds.isEmpty)
        #expect(state.reports.generatingRecoveryForEventId == nil)
    }

    @Test func nothingIsAskedOfTheServerWhileAIIsOff() {
        let state = app(nights: [night("friday")], drinks: [beers(on: "friday", 2)])
        state.reports.failedReportEventIds = ["friday"]

        state.reports.generateRecoveryBrief(for: "friday")
        #expect(state.reports.nightRecoveries.isEmpty)

        state.reports.retryNightReport(eventId: "friday")
        #expect(state.reports.failedReportEventIds.isEmpty)
        #expect(state.reports.generatingReportForEventId == nil)
    }

    @Test func aMorningPlanNeedsAtLeastOneSymptom() {
        let state = app(nights: [night("friday")], drinks: [beers(on: "friday", 2)])
        state.reports.requestMorningPlan(eventId: "friday", symptoms: [])
        #expect(state.reports.buildingMorningPlanFor == nil)
        #expect(state.reports.morningPlanFailed.isEmpty)
    }
}
