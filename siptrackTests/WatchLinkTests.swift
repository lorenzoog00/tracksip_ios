import Foundation
import Testing
@testable import siptrack

/// What the iPhone and the Watch send each other survives the trip, and the Watch reads its
/// BAC off the curve the iPhone sent.
struct WatchLinkTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func requestsSurviveTheTrip() {
        let requests: [WatchLink.Request] = [.requestState, .startNight, .addDrink(typeId: "beer"), .addWater,
                                             .endNight(id: "n1")]
        for request in requests {
            #expect(WatchLink.read(WatchLink.Request.self, from: WatchLink.message(request)) == request)
        }
    }

    @Test func aSnapshotSurvivesTheTrip() {
        let night = WatchLink.Night(id: "n1", name: "Friday", drinkCount: 3,
                                    curve: [WatchLink.Sample(date: start, bac: 0.05)])
        let snapshot = WatchLink.Snapshot(night: night,
                                          drinkTypes: [WatchLink.DrinkChoice(id: "beer", name: "Beer",
                                                                             icon: "mug.fill", abv: 5)])
        #expect(WatchLink.read(WatchLink.Snapshot.self, from: WatchLink.message(snapshot)) == snapshot)
    }

    @Test func aMessageFromElsewhereReadsAsNothing() {
        #expect(WatchLink.read(WatchLink.Request.self, from: ["action": "addDrink"]) == nil)
    }

    @Test func readsTheBACOffTheCurve() {
        let night = WatchLink.Night(id: "n1", name: "Friday", drinkCount: 2, curve: [
            WatchLink.Sample(date: start, bac: 0.04),
            WatchLink.Sample(date: start.addingTimeInterval(600), bac: 0.06),
            WatchLink.Sample(date: start.addingTimeInterval(1200), bac: 0),
        ])
        #expect(night.bac(at: start.addingTimeInterval(-60)) == 0.04)
        #expect(abs(night.bac(at: start.addingTimeInterval(300)) - 0.05) < 0.000_001)
        #expect(night.bac(at: start.addingTimeInterval(3600)) == 0)
    }
}
