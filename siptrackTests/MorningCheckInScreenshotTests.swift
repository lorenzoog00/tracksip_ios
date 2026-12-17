import SwiftUI
import Testing
@testable import siptrack

/// Draws the morning check-in as it is before its rebuild into `morning-check-in/before/` of
/// the `screenshots` artifact, one screen tall, with its saves held off the simulator's files.
@Suite(.serialized)
@MainActor
struct MorningCheckInScreenshotTests {
    @Test func rendersEveryState() async throws {
        let store = DataStore.shared
        let held = store.holdsWrites
        store.holdsWrites = true
        defer { store.holdsWrites = held }

        let start = Date().addingTimeInterval(-10 * 3600)
        let night = NightEvent(id: "shot-morning", startTime: start, endTime: start.addingTimeInterval(4 * 3600),
                               drivingMode: false, createdAt: start)
        let ready = AppState()
        ready.events = [night]
        ready.userProfile.aiReportsEnabled = true
        let building = AppState()
        building.events = [night]
        building.userProfile.aiReportsEnabled = true
        building.buildingMorningPlanFor = night.id

        let pages: [ScreenshotRig.Page] = [("ready", ready), ("building", building)].map { name, state in
            (name: name, view: AnyView(NavigationStack {
                MorningCheckInView(eventId: night.id, preselected: .headache)
            }
            .environmentObject(state)
            .environment(Router())))
        }
        try await ScreenshotRig.shoot(pages, into: "morning-check-in/before") { view, text, scene in
            try await ScreenshotRig.draw(
                view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                height: ScreenshotRig.phoneHeight, in: scene)
        }
    }
}
