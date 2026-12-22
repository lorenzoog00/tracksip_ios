import Foundation
import Testing
import UserNotifications
@testable import siptrack

/// `ReportsStore` on a fake server, files in memory and no waiting between polls: what it asks
/// for, what it keeps, and what a failure leaves behind.
@MainActor
struct ReportsStoreTests {
    private static let user = "reports-store-user"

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

    /// A signed-in account with Friday's three beers and its AI switch on.
    private func store() -> ReportsStore {
        let store = ReportsStore(service: service, storage: storage, pause: { _ in })
        var profile = UserProfile()
        profile.aiReportsEnabled = true
        let drinks = [DrinkEntry(id: "beers", eventId: "friday", drinkTypeId: "beer",
                                 timestamp: Date().addingTimeInterval(-39 * 3600), quantity: 3,
                                 comment: nil, volumeOverrideMl: nil, abvOverride: nil)]
        store.nights = ReportsNights(
            uid: { Self.user }, profile: { profile }, nights: { [friday] }, log: { NightLog($0, from: drinks) })
        return store
    }

    // MARK: - Old recovery briefs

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
        #expect(service.removed == [MorningCheckIn.notificationId(eventId: "friday"), NightReel.notificationId(eventId: "friday")])
    }

    /// A night that ended a minute ago, and the store asked whether it makes a video.
    private func justEnded(makesVideo: Bool) -> (ReportsStore, NightEvent) {
        let start = Date().addingTimeInterval(-4 * 3600)
        let night = NightEvent(id: "tonight", userId: nil, name: "Tonight", startTime: start,
                               endTime: Date().addingTimeInterval(-60), drivingMode: false,
                               bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
        let store = ReportsStore(service: service, storage: storage, pause: { _ in })
        store.nights = ReportsNights(nights: { [night] })
        store.makesVideo = { $0.id == night.id && makesVideo }
        return (store, night)
    }

    @Test func aNightThatMakesAVideoGetsItsNotificationTheNextMorningSignedInOrNot() throws {
        let (store, night) = justEnded(makesVideo: true)
        store.scheduleReelNotification(for: night.id)
        let request = try #require(service.notified.first)
        #expect(service.notified.count == 1)
        #expect(request.identifier == NightReel.notificationId(eventId: night.id))
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        let end = try #require(night.endTime)
        let fire = try #require(NightReel.fireDate(nightEnd: end, now: Date()))
        let next = try #require(trigger.nextTriggerDate())
        // The trigger keeps whole seconds.
        #expect(abs(next.timeIntervalSince(fire)) < 1)
        // A night this store doesn't have gets none.
        store.scheduleReelNotification(for: "elsewhere")
        #expect(service.notified.count == 1)
    }

    @Test func aNightThatMakesNoVideoGetsNoNotification() {
        let (store, night) = justEnded(makesVideo: false)
        store.scheduleReelNotification(for: night.id)
        #expect(service.notified.isEmpty)
    }

    @Test func aNightThatEndedDaysAgoGetsNoVideoNotification() {
        let store = store()
        store.makesVideo = { _ in true }
        store.scheduleReelNotification(for: "friday")
        #expect(service.notified.isEmpty)
    }

    @Test func signingOutClearsEverythingAndItsMorningNotifications() async {
        storage.plans = ["friday": plan(for: "friday")]
        let store = store()
        store.load()
        #expect(store.morningPlans.count == 1)
        store.morningPlanFailed = ["friday"]
        service.queuedIds = [MorningCheckIn.notificationId(eventId: "friday"), "siptrack.ai-report",
                             NightReel.notificationId(eventId: "friday"), NightReel.notificationId(eventId: "older")]

        store.reset()
        #expect(store.morningPlans.isEmpty)
        #expect(store.morningPlanFailed.isEmpty)
        await settle { !service.removed.isEmpty }
        // The videos' notifications go too: they would open another account's nights.
        #expect(service.removed == [MorningCheckIn.notificationId(eventId: "friday"), NightReel.notificationId(eventId: "friday"),
                                    NightReel.notificationId(eventId: "older")])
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
