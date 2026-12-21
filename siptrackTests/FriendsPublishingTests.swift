import Foundation
import Testing
@testable import siptrack

/// Records each write to friends' screens. `attempt` tries once; `fails` makes every call throw.
@MainActor
final class FakeFriendsPublishing: FriendsPublishing {
    enum Call: Equatable {
        case write(SharedNight)
        case delete(startedAt: Date?)
        case writeEnded(SharedNight)
        case deleteEnded(startedAt: Date)
        case writeStats(ProfileStats, uid: String)
        case deleteStats(uid: String)
    }

    var calls: [Call] = []
    var fails = false
    var createdAt: Date? = Date(timeIntervalSince1970: 1_600_000_000)

    func attempt(_ operation: () async throws -> Void) async -> Bool {
        do { try await operation(); return true } catch { return false }
    }

    func writeSharedNight(_ night: SharedNight) async throws { try record(.write(night)) }
    func deleteSharedNight(startedAt: Date?) async throws { try record(.delete(startedAt: startedAt)) }
    func writeEndedSharedNight(_ night: SharedNight) async throws { try record(.writeEnded(night)) }
    func deleteEndedSharedNight(startedAt: Date) async throws { try record(.deleteEnded(startedAt: startedAt)) }
    func accountCreationDate() -> Date? { createdAt }
    func writeProfileStats(_ stats: ProfileStats, uid: String) async throws { try record(.writeStats(stats, uid: uid)) }
    func deleteProfileStats(uid: String) async throws { try record(.deleteStats(uid: uid)) }

    private func record(_ call: Call) throws {
        if fails { throw FriendsTestError() }
        calls.append(call)
    }
}

/// The night friends see and the stats card, over a fake backend and a folder of the test's.
@MainActor
struct FriendsPublishingTests {
    private let nights: NightStore
    private let service = FakeFriendsPublishing()
    private let sync: SharedNightSync
    private let stats: ProfileStatsPublisher
    private let start = Date().addingTimeInterval(-3600)

    init() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("friends-publishing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        nights = NightStore(storage: DataStore(directory: folder))
        nights.sources = NightSources(uid: { "u1" })
        sync = SharedNightSync(nights: nights, service: service)
        stats = ProfileStatsPublisher(nights: nights, sharedNight: sync, service: service)
    }

    private func night(_ id: String = "e1", ended: Bool = false, incognito: Bool = false) -> NightEvent {
        var event = NightEvent(id: id, userId: "u1", name: nil, startTime: start,
                               endTime: ended ? start.addingTimeInterval(1800) : nil, drivingMode: false,
                               bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
        event.incognito = incognito
        return event
    }

    private func drink(on eventId: String) -> DrinkEntry {
        DrinkEntry(id: UUID().uuidString, eventId: eventId, drinkTypeId: "beer", timestamp: start.addingTimeInterval(60),
                   quantity: 1, comment: nil, volumeOverrideMl: nil, abvOverride: nil)
    }

    private var writes: Int { service.calls.filter { if case .write = $0 { true } else { false } }.count }

    // MARK: - Shared night

    @Test func writesOnlyWithAUsernameAndMergedCloudDataAndOnlyOnce() async {
        nights.events = [night()]
        sync.sync()
        sync.hasUsername = true
        sync.sync()
        await settle()
        #expect(service.calls.isEmpty)

        sync.hasAppliedCloudData = true
        sync.sync()
        await settle { writes == 1 }
        sync.sync()
        await settle()
        #expect(writes == 1)

        // "Retry" sends it again.
        sync.resend()
        await settle { writes == 2 }
        #expect(writes == 2)
    }

    @Test func incognitoDeletesWithoutAUsernameOrAMerge() async {
        nights.events = [night(incognito: true)]
        sync.sync()
        await settle { !service.calls.isEmpty }
        #expect(service.calls == [.delete(startedAt: start)])
    }

    @Test func aFailedWriteIsReported() async {
        var failed = false
        sync.failed = { failed = true }
        sync.hasUsername = true
        sync.hasAppliedCloudData = true
        service.fails = true
        nights.events = [night()]
        sync.sync()
        #expect(await settle { failed })
    }

    @Test func deletingTheSharedNightTakesItAndItsCopyOff() async {
        let ended = night(ended: true)
        nights.events = [ended]
        #expect(sync.sharedEvent()?.id == ended.id)
        nights.events = []
        sync.nightDeleted(ended, wasShared: true)
        await settle { service.calls.count == 2 }
        #expect(service.calls.contains(.deleteEnded(startedAt: start)))
        #expect(service.calls.contains(.delete(startedAt: start)))
    }

    @Test func theEndedNightKeepsItsCopyOnlyWhenItMayBeShared() async {
        nights.events = [night(ended: true)]
        nights.entries = [drink(on: "e1")]
        sync.ensureEndedCopy()
        sync.hasUsername = true
        sync.hasAppliedCloudData = true
        sync.ensureEndedCopy()
        await settle { !service.calls.isEmpty }
        #expect(service.calls.count == 1)
        guard case .writeEnded(let copy) = service.calls.first else { Issue.record("no copy"); return }
        #expect(copy.endedAt != nil)
    }

    @Test func signingOutForgetsTheUsernameAndTheMerge() {
        sync.hasUsername = true
        sync.hasAppliedCloudData = true
        sync.signedOut()
        #expect(!sync.hasUsername)
        #expect(!sync.hasAppliedCloudData)
    }

    // MARK: - Profile stats

    @Test func statsWaitForTheMergeThenWriteOnlyAChange() async {
        nights.events = [night(ended: true)]
        nights.entries = [drink(on: "e1")]
        sync.hasUsername = true
        stats.publish()
        await settle()
        #expect(service.calls.isEmpty)
        #expect(stats.held)

        sync.hasAppliedCloudData = true
        stats.publish()
        await settle { !service.calls.isEmpty }
        #expect(!stats.held)
        guard case .writeStats(let written, let uid) = service.calls.first else { Issue.record("no write"); return }
        #expect(uid == "u1")
        #expect(written.nights == 1)

        stats.publish()
        await settle()
        #expect(service.calls.count == 1)
    }

    @Test func sharingOffDeletesOnce() async {
        var profile = UserProfile()
        profile.shareStatsWithFriends = false
        nights.sources.profile = { profile }
        stats.publish()
        await settle { !service.calls.isEmpty }
        stats.publish()
        await settle()
        #expect(service.calls == [.deleteStats(uid: "u1")])
    }

    @Test func aForegroundHoldsStatsNeverComputed() {
        stats.foregrounded()
        #expect(stats.held)
        stats.signedOut()
        #expect(!stats.held)
    }
}
