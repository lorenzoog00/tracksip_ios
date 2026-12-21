import Foundation
@testable import siptrack

/// A live night on app state, for the pictures of the night screen and its sheets: started
/// 2h 40m ago, driving, with a ceiling; four drinks, a water and a snack. Its logs are saved
/// in the app's files under `prefix`; `removeSaved()` takes them out again.
@MainActor
enum NightScreenFixture {
    static let prefix = "nightshot-"
    static let liveId = prefix + "night"

    static var profile: UserProfile {
        var profile = UserProfile()
        profile.weightKg = 80
        profile.sex = .male
        profile.birthYear = 1990
        profile.showCalories = true
        return profile
    }

    /// - Parameters:
    ///   - driving: A driving night, over its limit by now.
    ///   - ceiling: The night's ceiling, under the level now.
    static func appState(driving: Bool = true, ceiling: Double? = 0.05) -> AppLifecycle {
        let now = Date()
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        func logged(_ id: String, _ type: String, _ minutes: Double, quantity: Int = 1,
                    size: String? = nil) -> DrinkEntry {
            DrinkEntry(id: prefix + id, eventId: liveId, drinkTypeId: type, timestamp: ago(minutes),
                       quantity: quantity, comment: nil, volumeOverrideMl: nil, abvOverride: nil,
                       servingSizeLabel: size)
        }
        let state = AppLifecycle()
        state.session.currentUserId = nil
        state.drinkCatalog.customDrinkTypes = []
        state.profileStore.userProfile = profile
        state.liveNight.activeWarnings = []
        state.nightStore.events = [NightEvent(
            id: liveId, userId: nil, name: "Rooftop", startTime: ago(160), endTime: nil,
            drivingMode: driving, bacLimit: nil, targetBAC: ceiling, notes: nil, aiReport: nil,
            createdAt: ago(160), stomachState: nil, stomachStateTimestamp: nil
        )]
        state.nightStore.entries = [logged("d1", "beer", 150), logged("d2", "beer", 115, quantity: 2),
                         logged("d3", "margarita", 70), logged("d4", "tequila", 6, size: "Double")]
        state.nightStore.waterEntries = [WaterEntry(id: prefix + "w1", eventId: liveId, timestamp: ago(90), volumeMl: 250)]
        state.nightStore.foodEntries = [FoodEntry(id: prefix + "s1", eventId: liveId, type: .snack, timestamp: ago(100))]
        state.nightStore.drinkUndo.entry = nil
        state.nightStore.waterUndo.entry = nil
        state.liveNight.bacTick = now
        return state
    }

    /// Takes the fixture's logs back out of the app's files.
    static func removeSaved() {
        let ds = DataStore.shared
        ds.saveEntries(ds.loadEntries().filter { !$0.eventId.hasPrefix(prefix) })
        ds.saveWaterEntries(ds.loadWaterEntries().filter { !$0.eventId.hasPrefix(prefix) })
        ds.saveFoodEntries(ds.loadFoodEntries().filter { !$0.eventId.hasPrefix(prefix) })
    }

    // MARK: - A chart, at fixed times

    /// Sat 5 Dec 2026, 9:10 PM, plus `hours`, in the simulator's time zone.
    static func time(_ hours: Double) -> Date {
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 12
        parts.day = 5
        parts.hour = 21
        parts.minute = 10
        let start = Calendar.current.date(from: parts) ?? Date(timeIntervalSince1970: 1_796_500_000)
        return start.addingTimeInterval(hours * 3600)
    }

    /// A night 2h 40m in, its curve and the drinks of each hour, as the chart card takes it.
    static func chart(finished: Bool = false) -> NightBACChartData {
        let event = NightEvent(id: "chart", userId: nil, name: "Rooftop", startTime: time(0), endTime: nil,
                               drivingMode: false, bacLimit: nil, targetBAC: nil, notes: nil, aiReport: nil,
                               createdAt: time(0), stomachState: nil, stomachStateTimestamp: nil)
        let entries = [("c1", "beer", 0.15), ("c2", "tequila", 0.5), ("c3", "margarita", 1.0), ("c4", "beer", 2.0)]
            .map { DrinkEntry(id: $0.0, eventId: "chart", drinkTypeId: $0.1, timestamp: time($0.2), quantity: 1,
                              comment: nil, volumeOverrideMl: nil, abvOverride: nil) }
        let log = NightLog(event: event, entries: entries, water: [], food: [])
        let now = time(2 + 40.0 / 60)
        let samples = NightStats.timeline(log, drinkTypes: DrinkType.presets, profile: profile)
        let bac = NightStats.currentBAC(log, drinkTypes: DrinkType.presets, profile: profile, asOf: now)
        return NightBACChartData(eventStart: time(0), now: now, currentBAC: bac, samples: samples,
                                 entries: entries, drinkTypes: DrinkType.presets, isFinished: finished)
    }
}
