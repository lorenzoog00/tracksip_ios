//
//  FirestoreValuesTests.swift
//  siptrackTests
//

import Testing
import Foundation
import FirebaseFirestore
@testable import siptrack

/// The models keep `Date`; `FirestoreValues` is what Firestore sees. These pin the wire
/// format the mapping writes, so moving the Timestamps out of the models changed nothing
/// that friends' phones or the rules read.
struct FirestoreValuesTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private var night: SharedNight {
        SharedNight(
            startedAt: start, endedAt: start.addingTimeInterval(3600),
            lastDrinkAt: start.addingTimeInterval(600), expiresAt: start.addingTimeInterval(90_000),
            samples: [0, 0.02, 0.04],
            drinks: [SharedDrink(name: "Beer", icon: "beer-outline", at: start.addingTimeInterval(600))]
        )
    }

    @Test func aSharedNightIsStoredAsBefore() throws {
        let stored = FirestoreValues.encoded(night.firestoreData())
        #expect(Set(stored.keys) == ["started_at", "ended_at", "last_drink_at", "expires_at", "samples", "drinks"])
        #expect(stored["started_at"] as? Int64 == 1_700_000_000_000)
        #expect(stored["ended_at"] as? Int64 == 1_700_003_600_000)
        #expect(stored["last_drink_at"] as? Int64 == 1_700_000_600_000)
        #expect(stored["expires_at"] as? Timestamp == Timestamp(date: start.addingTimeInterval(90_000)))
        #expect(stored["samples"] as? [Double] == [0, 0.02, 0.04])
        let drinks = try #require(stored["drinks"] as? [[String: Any]])
        #expect(drinks.count == 1)
        #expect(drinks.first?["name"] as? String == "Beer")
        #expect(drinks.first?["icon"] as? String == "beer-outline")
        #expect(drinks.first?["at"] as? Int64 == 1_700_000_600_000)
    }

    @Test func aStoredSharedNightReadsBack() {
        let stored = FirestoreValues.encoded(night.firestoreData())
        #expect(SharedNight(firestore: FirestoreValues.decoded(stored), now: start) == night)
    }

    @Test func timestampsAtAnyDepthReadAsDates() {
        let at = Timestamp(seconds: 1_700_000_000, nanoseconds: 0)
        let read = FirestoreValues.decoded([
            "seen_at": at,
            "latest": [["at": at, "text": "hi"]],
            "count": 3
        ])
        #expect(read["seen_at"] as? Date == start)
        let latest = read["latest"] as? [[String: Any]]
        #expect(latest?.first?["at"] as? Date == start)
        #expect(latest?.first?["text"] as? String == "hi")
        #expect(read["count"] as? Int == 3)
        #expect(ThreadValue.date(read["seen_at"]) == start)
    }
}
