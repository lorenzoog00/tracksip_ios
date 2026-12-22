import Foundation
import Testing
@testable import siptrack

/// Records each call to the account. `attempt` tries once; `fails` makes every write throw.
@MainActor
final class FakeCloudSync: CloudSyncService {
    enum Call: Equatable {
        case event(String), entry(String), drinkType(String), deleteDrinkType(String)
        case challenge(String), deleteChallenge(String), profile(explicitShareStats: Bool), deleteCoachReport(String)
        case deleteEvent(String), deleteEntry(String)
    }

    var calls: [Call] = []
    var pulls = 0
    var fails = false
    var pulled = FirebaseManager.PulledData(events: [], entries: [], drinkTypes: [], challenges: [],
                                            profile: nil, coachReports: [])

    func pullUserData() async -> FirebaseManager.PulledData { pulls += 1; return pulled }
    func attempt(_ operation: () async throws -> Void) async -> Bool {
        do { try await operation(); return true } catch { return false }
    }
    func pushEvent(_ event: NightEvent, logs: CloudNightLogs) async throws { try record(.event(event.id)) }
    func pushEntry(_ entry: DrinkEntry) async throws { try record(.entry(entry.id)) }
    func deleteEvent(_ id: String) async throws { try record(.deleteEvent(id)) }
    func deleteEntry(_ id: String) async throws { try record(.deleteEntry(id)) }
    func pushDrinkType(_ type: DrinkType) async throws { try record(.drinkType(type.id)) }
    func deleteDrinkType(_ id: String) async throws { try record(.deleteDrinkType(id)) }
    func pushChallenge(_ challenge: Challenge) async throws { try record(.challenge(challenge.id)) }
    func deleteChallenge(_ id: String) async throws { try record(.deleteChallenge(id)) }
    func pushProfile(_ profile: UserProfile, explicitShareStats: Bool) async throws {
        try record(.profile(explicitShareStats: explicitShareStats))
    }
    func deleteCoachReport(reportId: String) async throws { try record(.deleteCoachReport(reportId)) }

    private func record(_ call: Call) throws {
        if fails { throw FriendsTestError() }
        calls.append(call)
    }
}

/// Pins how a pull of the account is merged into the stores (`CloudSync.apply`), what
/// "Retry" sends again, and which store changes reach the account, over a fake backend.
///
/// Each test runs over a folder of its own (`TestApp`).
@MainActor
struct CloudSyncTests {
    private let cloud = FakeCloudSync()
    private let start = Date().addingTimeInterval(-86400)

    private func withAppState(_ body: (AppLifecycle) async throws -> Void) async throws {
        defer { Haptics.shared.setEnabled(DataStore.shared.loadUserProfile().hapticsEnabled) }
        let state = TestApp(cloud: cloud).state
        try #require(state.localDataReady)
        state.session.currentUserId = nil
        state.nightStore.events = []; state.nightStore.entries = []; state.drinkCatalog.customDrinkTypes = []; state.challengesStore.challenges = []; state.coach.coachReports = []
        cloud.calls = []
        try await body(state)
    }

    /// Lets the background pushes run until `done` holds.
    private func settle(until done: () -> Bool) async {
        for _ in 0..<200 where !done() { await Task.yield() }
    }

    private func night(_ id: String) -> NightEvent {
        NightEvent(id: id, userId: "me", name: nil, startTime: start, endTime: start.addingTimeInterval(3600),
                   drivingMode: false, bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
    }

    private func entry(_ id: String, night: String) -> DrinkEntry {
        DrinkEntry(id: id, eventId: night, drinkTypeId: "beer", timestamp: start.addingTimeInterval(60), quantity: 1)
    }

    private func drink(_ id: String) -> DrinkType {
        DrinkType(id: id, name: id, defaultVolumeMl: 330, defaultAbv: 5, caloriesPerServing: 0, isPreset: false,
                  icon: "flask", defaultDrinkingDurationMinutes: 20)
    }

    private func goal(_ id: String) -> Challenge {
        Challenge(id: id, type: .maxDrinksPerNight, target: 4, startDate: start,
                  endDate: start.addingTimeInterval(86400), createdAt: start, completed: false)
    }

    private func report(_ id: String) -> CoachReport {
        CoachReport(id: id, type: .weekly, periodStart: start, periodEnd: start, report: "r", createdAt: start)
    }

    // MARK: - Merging a pull

    @Test func aPullAddsWhatIsNewAndKeepsWhatIsLocal() async throws {
        try await withAppState { state in
            state.nightStore.events = [night("local")]
            state.challengesStore.challenges = [goal("g-local")]
            let pulled = FirebaseManager.PulledData(
                events: [night("cloud"), night("local")], entries: [entry("d1", night: "cloud")],
                drinkTypes: [drink("house-red")], challenges: [goal("g-cloud")], profile: nil,
                coachReports: [report("w1")])

            state.cloudSync.apply(pulled)

            #expect(Set(state.nightStore.events.map(\.id)) == ["local", "cloud"])
            #expect(state.nightStore.entries.map(\.id) == ["d1"])
            #expect(state.drinkCatalog.customDrinkTypes.map(\.id) == ["house-red"])
            #expect(Set(state.challengesStore.challenges.map(\.id)) == ["g-local", "g-cloud"])
            #expect(state.coach.coachReports.map(\.id) == ["w1"])
        }
    }

    @Test func onlyAServerPullReleasesTheSharedNight() async throws {
        try await withAppState { state in
            var pulled = cloud.pulled
            state.cloudSync.apply(pulled)
            #expect(!state.sharedNight.hasAppliedCloudData)
            pulled.succeeded = true
            state.cloudSync.apply(pulled)
            #expect(state.sharedNight.hasAppliedCloudData)
        }
    }

    @Test func theLocalProfileGoesUpOnlyWhenTheServerSaysThereIsNone() async throws {
        try await withAppState { state in
            var pulled = cloud.pulled
            state.cloudSync.apply(pulled)
            await settle { false }
            #expect(cloud.calls.isEmpty)

            pulled.profileMissing = true
            state.cloudSync.apply(pulled)
            await settle { !cloud.calls.isEmpty }
            #expect(cloud.calls == [.profile(explicitShareStats: false)])
        }
    }

    @Test func aFullPullHoldsTheStatsUntilTheMergeCanPublishThem() async throws {
        try await withAppState { state in
            state.profileStats.held = false
            state.cloudSync.apply(cloud.pulled, full: true)
            #expect(state.profileStats.held)
        }
    }

    // MARK: - Retry and store changes

    @Test func retryPullsThenSendsEverythingAgainInOrder() async throws {
        try await withAppState { state in
            state.nightStore.events = [night("n1")]
            state.nightStore.entries = [entry("d1", night: "n1")]
            state.drinkCatalog.customDrinkTypes = [drink("house-red")]
            state.challengesStore.challenges = [goal("g1")]
            state.session.syncFailed = true
            let pulls = cloud.pulls

            state.cloudSync.retrySync()
            #expect(!state.session.syncFailed)
            await settle { cloud.calls.contains(.profile(explicitShareStats: false)) }

            #expect(cloud.pulls == pulls + 1)
            #expect(cloud.calls == [.event("n1"), .entry("d1"), .drinkType("house-red"), .challenge("g1"),
                                    .profile(explicitShareStats: false)])
            #expect(!state.session.syncFailed)
        }
    }

    @Test func aSecondRetryWhileOneRunsStartsNothing() async throws {
        try await withAppState { state in
            state.nightStore.events = [night("n1")]
            let pulls = cloud.pulls
            state.cloudSync.retrySync()
            state.cloudSync.retrySync()
            await settle { cloud.calls.contains(.profile(explicitShareStats: false)) }
            #expect(cloud.pulls == pulls + 1)
            #expect(cloud.calls.filter { $0 == .event("n1") }.count == 1)
        }
    }

    @Test func aPullRemovesAnEndedNightDeletedOnAnotherDevice() async throws {
        try await withAppState { state in
            state.session.currentUserId = "me"
            state.nightStore.events = [night("n1"), night("n2")]
            state.nightStore.entries = [entry("d1", night: "n1")]
            let write = state.nightStore.beginCloudWrite(.night("n1"))
            state.nightStore.finishCloudWrite(.night("n1"), write: write)
            var data = cloud.pulled
            data.events = [night("n2")]
            data.succeeded = true
            data.eventIds = ["n2"]
            data.entryIds = []

            state.cloudSync.apply(data)

            #expect(state.nightStore.events.map(\.id) == ["n2"])
            #expect(state.nightStore.entries.isEmpty)
            #expect(!cloud.calls.contains(.deleteEvent("n1")))
            state.session.currentUserId = nil
        }
    }

    @Test func retrySendsADeleteThatNeverArrived() async throws {
        try await withAppState { state in
            state.session.currentUserId = "me"
            _ = state.nightStore.beginCloudWrite(.night("gone"))
            #expect(state.nightStore.unsentDeletes == [.night("gone")])

            state.cloudSync.retrySync()
            await settle { cloud.calls.contains(.profile(explicitShareStats: false)) }

            #expect(cloud.calls.contains(.deleteEvent("gone")))
            #expect(state.nightStore.unsentDeletes.isEmpty)
            state.session.currentUserId = nil
        }
    }

    /// A resend reads the record when its turn comes: one deleted meanwhile goes as a delete,
    /// never as the copy "Retry" saw.
    @Test func aResendOfADrinkDeletedMeanwhileSendsTheDelete() async throws {
        try await withAppState { state in
            state.nightStore.entries = [entry("d1", night: "n1")]
            state.cloudSync.resend(.drink("d1"))
            state.nightStore.entries = []
            await settle { cloud.calls.contains(.deleteEntry("d1")) }
            #expect(cloud.calls == [.deleteEntry("d1")])
        }
    }

    @Test func aWriteQueuedUnderOneAccountIsDroppedUnderAnother() async {
        let fake = FakeCloudSync()
        var uid: String? = "a"
        let push = CloudSync.push(fake, uid: { uid }) {}
        push { try await fake.pushEvent(night("n1"), logs: CloudNightLogs()) }
        uid = "b"
        push { try await fake.pushEvent(night("n2"), logs: CloudNightLogs()) }
        for _ in 0..<100 where fake.calls.isEmpty { await Task.yield() }
        #expect(fake.calls == [.event("n2")])
    }

    @Test func deletingADrinkTypeKeepsTheDoseOfTheDrinksLoggedWithIt() async throws {
        try await withAppState { state in
            let house = DrinkType(id: "house", name: "House red", defaultVolumeMl: 150, defaultAbv: 12,
                                  caloriesPerServing: 0, isPreset: false, icon: "wineglass",
                                  defaultDrinkingDurationMinutes: 20)
            state.drinkCatalog.customDrinkTypes = [house]
            state.nightStore.events = [night("n1")]
            var strong = entry("d2", night: "n1")
            strong.drinkTypeId = "house"
            strong.abvOverride = 14
            var plain = entry("d1", night: "n1")
            plain.drinkTypeId = "house"
            state.nightStore.entries = [plain, strong]

            state.drinkCatalog.delete("house")

            #expect(state.nightStore.entries.map(\.volumeOverrideMl) == [150, 150])
            #expect(state.nightStore.entries.map(\.abvOverride) == [12, 14])
        }
    }

    @Test func aDrinkKeepsItsDoseOnAPhoneWhoseCatalogLacksItsType() async throws {
        try await withAppState { state in
            let house = DrinkType(id: "house", name: "House red", defaultVolumeMl: 150, defaultAbv: 12,
                                  caloriesPerServing: 0, isPreset: false, icon: "wineglass",
                                  defaultDrinkingDurationMinutes: 20)
            state.drinkCatalog.customDrinkTypes = [house]
            state.nightStore.events = [night("n1")]
            let logged = state.nightOps.addDrink(eventId: "n1", drinkTypeId: "house")
            let withType = state.nightStore.peakBAC(for: state.nightStore.events[0])

            // Another phone that never got the type: only the drink itself travels.
            state.drinkCatalog.customDrinkTypes = []

            let entry = try #require(state.nightStore.entries.first { $0.id == logged })
            #expect(entry.volumeOverrideMl == 150 && entry.abvOverride == 12)
            #expect(withType > 0)
            // Same dose; only how long the drink takes to finish falls back to the default.
            #expect(abs(state.nightStore.peakBAC(for: state.nightStore.events[0]) - withType) < withType * 0.05)
        }
    }

    @Test func aPullKeepsADrinkTypeThatLoggedDrinksStillUse() async throws {
        try await withAppState { state in
            let mine = drink("made-offline")
            state.drinkCatalog.customDrinkTypes = [mine, drink("unused")]
            var logged = entry("d1", night: "n1")
            logged.drinkTypeId = "made-offline"
            state.nightStore.entries = [logged]
            var data = cloud.pulled
            data.drinkTypes = [drink("from-cloud")]
            state.cloudSync.apply(data)
            #expect(state.drinkCatalog.customDrinkTypes.map(\.id) == ["from-cloud", "made-offline"])
        }
    }

    @Test func aRetryThatStillFailsLightsSyncFailedAgain() async throws {
        try await withAppState { state in
            cloud.fails = true
            let pulls = cloud.pulls
            state.cloudSync.retrySync()
            await settle { state.session.syncFailed }
            #expect(cloud.pulls == pulls + 1)
            #expect(state.session.syncFailed)
        }
    }

    @Test func goalsAndDrinksSendTheirChangesToTheAccount() async throws {
        try await withAppState { state in
            state.challengesStore.add(goal("g1"))
            state.drinkCatalog.save(drink("house-red"))
            await settle { cloud.calls.count == 2 }
            #expect(cloud.calls == [.challenge("g1"), .drinkType("house-red")])
        }
    }

    @Test func aWriteThatFailsLightsSyncFailed() async throws {
        try await withAppState { state in
            cloud.fails = true
            state.session.syncFailed = false
            state.challengesStore.add(goal("g1"))
            await settle { state.session.syncFailed }
            #expect(state.session.syncFailed)
        }
    }
}

/// The account's writes leave one at a time, in the order they were made, however long each
/// one takes.
@MainActor
struct CloudWriteQueueTests {
    final class Log { var done: [Int] = [] }

    @Test func writesFinishInTheOrderTheyWereMade() async {
        let queue = CloudWriteQueue()
        let log = Log()
        queue.enqueue { try? await Task.sleep(for: .milliseconds(30)); log.done.append(1) }
        queue.enqueue { log.done.append(2) }
        queue.enqueue { try? await Task.sleep(for: .milliseconds(5)); log.done.append(3) }
        await queue.drain()
        #expect(log.done == [1, 2, 3])
    }

    /// A delete and its undo reach the account as they happened, even when the delete is slow.
    @Test func aDeleteAndItsUndoArriveInOrder() async {
        let log = Log()
        let push = CloudSync.push(FakeCloudSync(), uid: { nil }) {}
        push { try await Task.sleep(for: .milliseconds(30)); log.done.append(1) }
        push { log.done.append(2) }
        for _ in 0..<100 where log.done.count < 2 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(log.done == [1, 2])
    }
}
