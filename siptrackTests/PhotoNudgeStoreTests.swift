import Foundation
import Testing
@testable import siptrack

/// "Add photo" after a drink (`PhotoNudgeStore`): shown where the photo would post, gone once
/// a photo is taken, it runs out, or the account turns out to have no username.
@MainActor
struct PhotoNudgeStoreTests {
    /// A clock whose sleeps end at once: the nudge runs out as soon as the test yields.
    private struct ImmediateClock: Clock {
        var now: ContinuousClock.Instant { .now }
        var minimumResolution: Duration { .zero }
        func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws {}
    }

    private func night(_ id: String = "n1", incognito: Bool = false) -> NightEvent {
        var night = NightEvent(id: id, userId: nil, name: nil, startTime: Date().addingTimeInterval(-3600),
                               endTime: nil, drivingMode: false, bacLimit: nil, notes: nil, aiReport: nil,
                               createdAt: Date())
        night.incognito = incognito
        return night
    }

    @Test func aDrinkOnTheRunningNightShowsTheNudge() {
        let store = PhotoNudgeStore()
        store.postingIdentity = .username
        store.drinkLogged(on: "n1", incognito: false, activeEventId: "n1")
        #expect(store.nudge?.eventId == "n1")
        #expect(store.shows(on: night()))
        #expect(!store.shows(on: night("n2")))
        #expect(store.until(for: night()).map { abs($0.timeIntervalSinceNow - PhotoNudge.duration) < 5 } == true)
    }

    @Test func anIncognitoNightIsNeverNudged() {
        let store = PhotoNudgeStore()
        store.postingIdentity = .username
        store.drinkLogged(on: "n1", incognito: true, activeEventId: "n1")
        #expect(store.nudge == nil)
        // A nudge from before the night turned incognito no longer shows on it.
        store.drinkLogged(on: "n1", incognito: false, activeEventId: "n1")
        #expect(!store.shows(on: night(incognito: true)))
        #expect(store.until(for: night(incognito: true)) == nil)
    }

    @Test func noUsernameNeverNudgesAndClearsAShownNudge() {
        let store = PhotoNudgeStore()
        var cleared: [String] = []
        store.cleared = { cleared.append($0) }
        store.postingIdentity = .noUsername
        store.drinkLogged(on: "n1", incognito: false, activeEventId: "n1")
        #expect(store.nudge == nil)

        // Unknown may post: the nudge shows until the profile says there is no username.
        store.postingIdentity = .unknown
        store.drinkLogged(on: "n1", incognito: false, activeEventId: "n1")
        #expect(store.shows(on: night()))
        store.postingIdentity = .noUsername
        #expect(store.nudge == nil)
        #expect(cleared == ["n1"])
    }

    @Test func aPhotoOnThatNightClearsTheNudge() {
        let store = PhotoNudgeStore()
        var cleared: [String] = []
        store.cleared = { cleared.append($0) }
        store.drinkLogged(on: "n1", incognito: false, activeEventId: "n1")
        store.photoTaken(on: "other")
        #expect(store.nudge != nil)
        #expect(cleared.isEmpty)
        store.photoTaken(on: "n1")
        #expect(store.nudge == nil)
        #expect(cleared == ["n1"])
    }

    @Test func aDrinkOnANightThatIsNotRunningIsNotNudged() {
        let store = PhotoNudgeStore()
        store.drinkLogged(on: "old", incognito: false, activeEventId: "n1")
        #expect(store.nudge == nil)
    }

    @Test func theNudgeRunsOutAndTellsTheLockScreen() async {
        let store = PhotoNudgeStore(clock: ImmediateClock())
        var cleared: [String] = []
        store.cleared = { cleared.append($0) }
        store.drinkLogged(on: "n1", incognito: false, activeEventId: "n1")
        for _ in 0..<100 where store.nudge != nil { await Task.yield() }
        #expect(store.nudge == nil)
        #expect(cleared == ["n1"])
    }
}
