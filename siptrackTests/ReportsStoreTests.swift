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

    // MARK: - Nights that come back

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A store with one ended night `daysAgo` days ago, of so many beers and photos.
    private func store(nightDaysAgo daysAgo: Double, beers: Int = 3, photos: [String] = ["p1", "p2", "p3"],
                       memories: Bool = true) -> ReportsStore {
        let store = ReportsStore(service: service, storage: storage, pause: { _ in })
        var profile = UserProfile()
        profile.notifications.bringsMemories = memories
        let start = Self.now.addingTimeInterval(-daysAgo * 86_400)
        let night = NightEvent(id: "old", userId: Self.user, name: "Old", startTime: start,
                               endTime: start.addingTimeInterval(4 * 3600), drivingMode: false,
                               bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
        let drinks = [DrinkEntry(id: "beers", eventId: "old", drinkTypeId: "beer",
                                 timestamp: start.addingTimeInterval(3600), quantity: beers,
                                 comment: nil, volumeOverrideMl: nil, abvOverride: nil)]
        store.nights = ReportsNights(uid: { Self.user }, profile: { profile }, nights: { [night] },
                                     log: { NightLog($0, from: drinks) }, photos: { _ in photos })
        return store
    }

    @Test func theComingMemoriesAreQueuedAndThePastOnesStayInTheBell() async throws {
        let store = store(nightDaysAgo: 95)
        service.queuedIds = ["siptrack.memory-m_1_gone", MorningCheckIn.notificationId(eventId: "old")]
        store.scheduleMemories(now: Self.now)
        #expect(service.notified.map(\.identifier) == ["siptrack.memory-m_2_old"])
        // One queued for a night that is gone is taken away; the morning's isn't touched.
        await settle { !service.removed.isEmpty }
        #expect(service.removed == ["siptrack.memory-m_1_gone"])
        // Not in the bell before its day; a week later it is, with the night's middle photo.
        #expect(store.recentMoments(now: Self.now).isEmpty)
        let moment = try #require(store.recentMoments(now: Self.now.addingTimeInterval(7 * 86_400)).first)
        #expect(moment.kind == .hundredDays)
        #expect(moment.coverId == "p2")
        #expect(moment.drinks == 3)
        // Gone from the bell 30 days after.
        #expect(store.recentMoments(now: Self.now.addingTimeInterval(37 * 86_400)).isEmpty)
    }

    @Test func aNightWithNoPhotosOrThatReachedDangerNeverComesBack() {
        for store in [store(nightDaysAgo: 95, photos: []), store(nightDaysAgo: 95, beers: 30),
                      store(nightDaysAgo: 95, memories: false)] {
            store.scheduleMemories(now: Self.now)
            #expect(store.recentMoments(now: Self.now.addingTimeInterval(7 * 86_400)).isEmpty)
        }
        #expect(service.notified.isEmpty)
    }

    @Test func aRecapOpenedStaysOpenedAndOnlyWhatIsInTheBellIsKept() async throws {
        storage.openedMoments?.ids = ["m_2_long-ago"]
        let store = store()
        let ready = try #require(store.recentMoments(now: Date()).first)
        #expect(ready.id == "m_0_friday")
        #expect(!ready.opened)

        store.momentsOpened(eventId: "friday")
        #expect(storage.openedMoments?.ids == ["m_0_friday"])
        #expect(store.recentMoments(now: Date()).map(\.opened) == [true])
    }

    @Test func aNightBegunBeforeTheMorningTakesTheEarlierOnesRowAway() {
        let store = store()
        var second = friday
        second.id = "saturday"
        second.startTime = friday.endTime?.addingTimeInterval(60) ?? friday.startTime
        second.endTime = nil
        store.nights.nights = { [friday, second] }
        #expect(store.recentMoments(now: Date()).isEmpty)
    }

    @Test func theNightsFromBeforeTheBellKeptThemAreNotNews() {
        storage.openedMoments = nil
        #expect(store().recentMoments(now: Date()).map(\.opened) == [true])
        #expect(storage.openedMoments != nil)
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
