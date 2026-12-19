import Foundation
import Testing
@testable import siptrack

/// `ReportsStore` on a fake server, files in memory and no waiting between polls: what it asks
/// for, what it keeps, and what a failure leaves behind.
@MainActor
struct ReportsStoreTests {
    private static let user = "reports-store-user"

    private struct Refused: Error {}

    private let service = FakeReportsService()
    private let storage = MemoryReportsStorage()
    private let friday: NightEvent = {
        let start = Date().addingTimeInterval(-40 * 3600)
        return NightEvent(id: "friday", userId: ReportsStoreTests.user, name: "Friday", startTime: start,
                          endTime: Date().addingTimeInterval(-36 * 3600), drivingMode: false,
                          bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
    }()

    private func plan(for id: String) -> MorningRecord {
        MorningRecord(id: id, symptoms: [.headache], severity: "heavy",
                      safety: PlanSafety(dontDrive: true, medicalHelp: false), plan: .sample,
                      createdAt: Date(timeIntervalSince1970: 1_795_161_600))
    }

    /// A signed-in account with Friday's three beers and its AI switch on. `saved` collects
    /// the reports kept on a night, `errors` the failures shown.
    private func store(saved: ((String, String) -> Void)? = nil,
                       errors: ((Error) -> Void)? = nil) -> ReportsStore {
        let store = ReportsStore(service: service, storage: storage, pause: { _ in })
        var profile = UserProfile()
        profile.aiReportsEnabled = true
        let drinks = [DrinkEntry(id: "beers", eventId: "friday", drinkTypeId: "beer",
                                 timestamp: Date().addingTimeInterval(-39 * 3600), quantity: 3,
                                 comment: nil, volumeOverrideMl: nil, abvOverride: nil)]
        store.nights = ReportsNights(
            uid: { Self.user }, profile: { profile }, nights: { [friday] }, drinks: { drinks },
            saveReport: saved ?? { _, _ in }, showError: errors ?? { _ in })
        return store
    }

    // MARK: - Night report

    @Test func aReportIsAskedForAfterTheNightIsSentAndKeptOnTheNight() async {
        var kept: [String: String] = [:]
        let store = store(saved: { kept[$0] = $1 })
        service.nightReports["friday"] = "\(ReportAlcoholDose.reportHeading) 3 beers"

        store.generateAiReport(for: "friday")
        #expect(store.generatingReportForEventId == "friday")
        await settle { store.generatingReportForEventId == nil }

        #expect(service.pushed == ["friday"])
        #expect(service.reportRequests["friday"]?["eventId"] as? String == "friday")
        #expect(service.reportRequests["friday"]?["eventName"] as? String == "Friday")
        #expect(kept == ["friday": "\(ReportAlcoholDose.reportHeading) 3 beers"])
        #expect(service.notified == ["siptrack.ai-report"])
        #expect(store.failedReportEventIds.isEmpty)
    }

    @Test func aReportThatNeverGetsItsHeadingFails() async {
        var kept: [String: String] = [:]
        let store = store(saved: { kept[$0] = $1 })
        service.nightReports["friday"] = "Still writing"

        store.generateAiReport(for: "friday")
        await settle { store.generatingReportForEventId == nil }

        #expect(kept.isEmpty)
        #expect(store.failedReportEventIds == ["friday"])
        #expect(service.notified.isEmpty)
    }

    @Test func aRefusedRequestShowsItsErrorAndCanBeRetried() async {
        var shown = 0
        let store = store(errors: { _ in shown += 1 })
        service.failure = Refused()

        store.generateAiReport(for: "friday")
        await settle { store.generatingReportForEventId == nil }
        #expect(shown == 1)
        #expect(store.failedReportEventIds == ["friday"])

        service.failure = nil
        service.nightReports["friday"] = "\(ReportAlcoholDose.reportHeading) 3 beers"
        store.retryNightReport(eventId: "friday")
        await settle { store.generatingReportForEventId == nil }
        #expect(store.failedReportEventIds.isEmpty)
    }

    // MARK: - Recovery brief

    @Test func theSeverityFollowsThePeakAndTheWater() {
        #expect(ReportsStore.recoverySeverity(peakBAC: 0.16, hydration: .great) == .rough)
        #expect(ReportsStore.recoverySeverity(peakBAC: 0.11, hydration: .none) == .rough)
        #expect(ReportsStore.recoverySeverity(peakBAC: 0.11, hydration: .balanced) == .moderate)
        #expect(ReportsStore.recoverySeverity(peakBAC: 0.07, hydration: .great) == .mild)
        #expect(ReportsStore.recoverySeverity(peakBAC: 0.07, hydration: .behind) == .moderate)
        #expect(ReportsStore.recoverySeverity(peakBAC: 0.05, hydration: .none) == .mild)
    }

    @Test func aBriefIsKeptPendingThenFilledIn() async {
        let store = store()
        service.briefs["friday"] = "Drink water."

        store.generateRecoveryBrief(for: "friday")
        #expect(storage.recoveries.map(\.id) == ["friday"])
        #expect(storage.recoveries.first?.report == nil)
        await settle { store.nightRecoveries.first?.report != nil }

        #expect(store.nightRecoveries.first?.report == "Drink water.")
        #expect(storage.recoveries.first?.report == "Drink water.")
        #expect(service.briefRequests["friday"]?["status"] as? String == "pending")

        // Asked once per night.
        store.generateRecoveryBrief(for: "friday")
        #expect(store.nightRecoveries.count == 1)
    }

    @Test func pendingBriefsFromAnEarlierRunAreFetched() async {
        let store = store()
        store.nightRecoveries = [NightRecovery(id: "friday", severity: .mild, report: nil, createdAt: Date())]
        service.briefs["friday"] = "Rest."

        store.syncPendingRecoveries()
        await settle { store.nightRecoveries.first?.report != nil }
        #expect(storage.recoveries.first?.report == "Rest.")
    }

    // MARK: - Morning plan

    @Test func aReadyPlanIsKeptAndItsNotificationTakenAway() async {
        let store = store()
        service.planResponse = (record: plan(for: "friday"), pending: false, remaining: nil)

        store.requestMorningPlan(eventId: "friday", symptoms: [.headache])
        #expect(store.buildingMorningPlanFor == "friday")
        await settle { store.buildingMorningPlanFor == nil }

        #expect(store.morningPlans["friday"] == plan(for: "friday"))
        #expect(storage.plans["friday"] == plan(for: "friday"))
        #expect(service.removed == [MorningCheckIn.notificationId(eventId: "friday")])
        // Final once made.
        store.requestMorningPlan(eventId: "friday", symptoms: [.nausea])
        #expect(service.planRequests == ["friday"])
    }

    @Test func aPlanStillBeingBuiltIsWaitedFor() async {
        let store = store()
        service.planResponse = (record: nil, pending: true, remaining: nil)
        service.plans["friday"] = plan(for: "friday")

        store.requestMorningPlan(eventId: "friday", symptoms: [.headache])
        await settle { store.buildingMorningPlanFor == nil }
        #expect(store.morningPlans["friday"] != nil)
        #expect(store.morningPlanFailed.isEmpty)
    }

    @Test func noPlanForThisCheckInIsNotAFailure() async {
        let store = store()
        service.failure = NSError(domain: "test", code: 9,
                                  userInfo: [FirebaseManager.callableStatusKey: "failed-precondition"])

        store.requestMorningPlan(eventId: "friday", symptoms: [.headache])
        await settle { store.buildingMorningPlanFor == nil }
        #expect(store.morningPlanUnavailable == ["friday"])
        #expect(store.morningPlanFailed.isEmpty)
    }

    @Test func plansComeBackOnlyForThisAccountsNights() async {
        let store = store()
        service.cloudPlans = [plan(for: "friday"), plan(for: "someone-elses-night")]

        store.restoreMorningPlans(uid: "another-account")
        await settle()
        #expect(store.morningPlans.isEmpty)

        store.restoreMorningPlans(uid: Self.user)
        await settle { !store.morningPlans.isEmpty }
        #expect(Set(store.morningPlans.keys) == ["friday"])
        #expect(storage.plans.keys.sorted() == ["friday"])
    }

    // MARK: - Keeping

    @Test func aDeletedNightTakesItsPlanBriefAndNotificationWithIt() {
        let store = store()
        store.morningPlans = ["friday": plan(for: "friday")]
        store.nightRecoveries = [NightRecovery(id: "friday", severity: .mild, report: "Rest.", createdAt: Date())]

        store.forget(eventId: "friday")
        #expect(store.morningPlans.isEmpty)
        #expect(store.nightRecoveries.isEmpty)
        #expect(storage.plans.isEmpty)
        #expect(storage.recoveries.isEmpty)
        #expect(service.removed == [MorningCheckIn.notificationId(eventId: "friday")])
    }

    @Test func signingOutClearsEverythingAndItsMorningNotifications() async {
        storage.plans = ["friday": plan(for: "friday")]
        let store = store()
        store.load()
        #expect(store.morningPlans.count == 1)
        store.morningPlanFailed = ["friday"]
        service.queuedIds = [MorningCheckIn.notificationId(eventId: "friday"), "siptrack.ai-report"]

        store.reset()
        #expect(store.morningPlans.isEmpty)
        #expect(store.morningPlanFailed.isEmpty)
        await settle { !service.removed.isEmpty }
        #expect(service.removed == [MorningCheckIn.notificationId(eventId: "friday")])
    }

    @Test func theRecapAndTheHomeCardReadTheNightsThroughTheStore() {
        let store = store()
        #expect(store.night("friday")?.name == "Friday")
        #expect(store.aiReportsEnabled)
        #expect(store.morningCheckInEventId() == "friday")
        let recap = store.morningRecap(for: friday)
        #expect(recap.hasPrefix("3 drinks · "))
        #expect(recap.hasSuffix(" · no water"))
    }
}
