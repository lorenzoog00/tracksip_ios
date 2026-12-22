import Foundation
import Testing
@testable import siptrack

/// The demo (`Demo/`, debug builds only): the switch that turns it on, and a world that holds
/// together whatever the hour it is launched at.
struct DemoWorldTests {
    @Test func runsOnlyInTheDemosOwnAppWithTheLaunchArgument() {
        let demoApp = "com.lorenzoog.siptrack.demo"
        #expect(DemoWorld.isOn(arguments: ["app", "-TracksipDemo", "YES"], bundleId: demoApp))
        #expect(DemoWorld.isOn(arguments: ["app", "-TracksipDemo", "1"], bundleId: demoApp))
        #expect(!DemoWorld.isOn(arguments: ["app", "-TracksipDemo", "YES"], bundleId: "com.lorenzoog.siptrack"))
        #expect(!DemoWorld.isOn(arguments: ["app", "-TracksipDemo", "NO"], bundleId: demoApp))
        #expect(!DemoWorld.isOn(arguments: ["app", "-TracksipDemo"], bundleId: demoApp))
        #expect(!DemoWorld.isOn(arguments: ["app"], bundleId: demoApp))
    }

    /// Every quarter hour of a day, evening and morning: tonight is the one running night (none
    /// in the morning), no night overlaps another or ends after `now`, and nothing is logged
    /// before its night starts or after `now`.
    @Test(arguments: [false, true]) func nightsNeverOverlapWhateverTheHour(morning: Bool) throws {
        let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_798_700_000))
        for quarter in 0..<96 {
            let now = midnight.addingTimeInterval(Double(quarter) * 900)
            let nights = DemoNights.nights(now: now, morning: morning)
            let running = nights.filter(\.event.isActive)
            #expect(running.map(\.event.id) == (morning ? [] : [DemoNights.liveId]), "at \(now)")
            let tonightStart = running.first?.event.startTime ?? now
            #expect(tonightStart <= now)
            let ended = nights.filter { !$0.event.isActive }.map(\.event).sorted { $0.startTime < $1.startTime }
            for night in ended {
                let end = try #require(night.endTime)
                #expect(end <= tonightStart && end <= now, "\(night.displayName) at \(now)")
            }
            for (earlier, later) in zip(ended, ended.dropFirst()) {
                #expect((earlier.endTime ?? now) <= later.startTime, "\(later.displayName) at \(now)")
            }
            for night in nights {
                let last = night.event.endTime ?? now
                #expect(night.sips.allSatisfy { night.event.startTime.addingTimeInterval($0.minute * 60) <= last })
            }
        }
    }

    /// Friends see the night I had last night as I logged it: the same start and end.
    @Test func friendsSeeLastNightAsILoggedIt() throws {
        let now = Date(timeIntervalSince1970: 1_798_740_000)
        let mine = try #require(DemoNights.nights(now: now).first { $0.event.id == DemoNights.lastNightId })
        let shared = try #require(DemoSocialWorld.evening(of: now).endedNights[DemoCast.me.uid]?.first)
        #expect(abs(shared.startedAt.timeIntervalSince(mine.event.startTime)) < 1)
        #expect(abs((shared.endedAt ?? now).timeIntervalSince(mine.event.endTime ?? now)) < 1)
    }

    /// The morning after: no night in progress, and last night is New Year's Eve, with its
    /// photos and a glass of water after each drink.
    @Test func theMorningAfterIsNewYearsEve() throws {
        let now = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_798_740_000)).addingTimeInterval(11 * 3600)
        let last = try #require(DemoNights.nights(now: now, morning: true).first { $0.event.id == DemoNights.lastNightId })
        #expect(last.event.name == "Año Nuevo 🎆")
        #expect(last.photos.count >= 4)
        let waters = last.sips.filter { if case .water = $0.what { true } else { false } }
        #expect(waters.count >= 3)
        let shared = try #require(DemoSocialWorld.evening(of: now, morning: true).endedNights[DemoCast.me.uid]?.first)
        #expect(abs(shared.startedAt.timeIntervalSince(last.event.startTime)) < 1)
    }

    /// Tonight Diego posts a minute after my toast and no other friend posts near it, so the
    /// feed brings up one ¡Salud!, Diego's, at midnight as at noon.
    @Test(arguments: [0.02, 12.0]) func myToastMakesOneCheersWithDiego(hour: Double) throws {
        let now = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_798_740_000))
            .addingTimeInterval(hour * 3600)
        let world = DemoSocialWorld.evening(of: now)
        let me = DemoCast.me.uid
        let items = world.liveNights.flatMap { owner, night in
            world.photos[NightKey(owner: owner, night: night).id, default: []].compactMap { post in
                world.profiles[owner].map { PhotoFeedItem(profile: $0, night: night, post: post, isMine: owner == me) }
            }
        }
        #expect(items.allSatisfy { $0.post.bac == nil })
        let pairs = Cheers.pairs(in: items)
        #expect(pairs.map(\.friend.post.owner) == [DemoCast.diego.uid])
        let shown = try #require(Cheers.next(pairs, shown: [], now: now))
        #expect(shown.friend.post.owner == DemoCast.diego.uid)
    }

    /// Tonight read back from disk names the night my photos are shared under, whatever
    /// fraction of a second the demo is launched at.
    @MainActor @Test func tonightReadBackFromDiskKeepsItsPhotos() throws {
        let now = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_798_740_000))
            .addingTimeInterval(12 * 3600 + 0.437)
        let folder = TestApp.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = DataStore(directory: folder)
        let seeded = try #require(DemoNights.nights(now: now).first { $0.event.id == DemoNights.liveId })
        storage.saveEvents([seeded.event])
        let tonight = try #require(storage.loadEvents().first)
        let key = NightKey(owner: DemoCast.me.uid, startedAt: SharedNight.ms(tonight.startTime), photoId: nil)
        #expect(!(DemoSocialWorld.evening(of: now).photos[key.id] ?? []).isEmpty)
    }

    /// The demo's pictures load; every other web request fails before it leaves the phone.
    @Test func theNetworkServesOnlyTheDemosPictures() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DemoURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let picture = DemoNetwork.serve(Data([0xFF, 0xD8, 0xFF]), as: "test-picture")
        let (data, response) = try await session.data(from: picture)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(data == Data([0xFF, 0xD8, 0xFF]))
        let outside = try #require(URL(string: "https://example.com/"))
        await #expect(throws: URLError.self) { _ = try await session.data(from: outside) }
    }
}
