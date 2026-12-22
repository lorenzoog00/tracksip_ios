//
//  CeilingCrossingTests.swift
//  siptrackTests
//

import Testing
import Foundation
@testable import siptrack

// The ceiling-crossed haptic fires once per night, and that has to hold across a
// force-quit, so the ids of the nights that have fired are kept on disk. These tests go
// through a real DataStore over a new, empty folder of their own: a fresh install, never
// this simulator's files.
@MainActor
struct CeilingCrossingTests {
    private let folder = TestApp.folder()
    private var store: DataStore { DataStore(directory: folder) }

    private var crossedFile: URL { folder.appendingPathComponent("siptrack_ceiling_crossed.json") }

    // MARK: - Persistence

    @Test func crossedEventId_survivesRelaunch_andKeepsTheCeilingLatched() {
        store.saveCeilingCrossedEventIds(["night-1"])
        #expect(FileManager.default.fileExists(atPath: crossedFile.path))

        // DataStore holds nothing in memory: every load re-reads the file, which is
        // exactly what a relaunched process does. Save then load is the relaunch.
        let reloaded = store.loadCeilingCrossedEventIds()
        #expect(reloaded.contains("night-1"))

        // The crossing the live tick would see on relaunch: 0.048 -> 0.052 over a
        // 0.05 ceiling. It stays silent for the night that already fired...
        let firedNight = HapticSpec.crossingFires(
            previousBAC: 0.048, currentBAC: 0.052, ceiling: 0.05,
            alreadyFired: reloaded.contains("night-1")
        )
        #expect(firedNight == false)

        // ...and the same crossing does fire for a night that is not in the set, so
        // the silence above comes from the persisted id and not from the inputs.
        let freshNight = HapticSpec.crossingFires(
            previousBAC: 0.048, currentBAC: 0.052, ceiling: 0.05,
            alreadyFired: reloaded.contains("night-2")
        )
        #expect(freshNight == true)
    }

    @Test func loadingFromAnEmptyStore_returnsAnEmptySet() {
        // No file at all, as on a fresh install or right after sign-out.
        let ids = store.loadCeilingCrossedEventIds()
        #expect(ids.isEmpty)
    }

    // MARK: - Pruning


    @Test func deletingAnEvent_forgetsItsCrossedId() {
        store.saveCeilingCrossedEventIds(["night-1", "night-2"])
        store.deleteEvent("night-1")

        #expect(store.loadCeilingCrossedEventIds() == ["night-2"])
    }

    @Test func deletingAnEventThatNeverFired_createsNoCrossedFile() {
        store.deleteEvent("night-3")

        #expect(!FileManager.default.fileExists(atPath: crossedFile.path))
    }

    // MARK: - Ceiling resolution

    /// A night as the New Night sheet builds it: a driving night carries `bacLimit`, any
    /// night may carry a personal `targetBAC`.
    private func night(targetBAC: Double?, bacLimit: Double?) -> NightEvent {
        NightEvent(
            id: "night", startTime: Date(), drivingMode: bacLimit != nil,
            bacLimit: bacLimit, targetBAC: targetBAC, createdAt: Date()
        )
    }

    @Test func ceiling_prefersThePersonalTarget() {
        #expect(LiveNightController.ceiling(for: night(targetBAC: 0.05, bacLimit: 0.08)) == 0.05)
    }

    @Test func ceiling_fallsBackToTheDrivingLimit() {
        #expect(LiveNightController.ceiling(for: night(targetBAC: nil, bacLimit: 0.08)) == 0.08)
    }

    @Test func ceiling_isNilWhenTheNightSetsNeither() {
        // Most nights. No legal-limit fallback: the haptic only ever fires for a
        // ceiling the user chose, so a night with none must fire nothing.
        #expect(LiveNightController.ceiling(for: night(targetBAC: nil, bacLimit: nil)) == nil)
    }
}
