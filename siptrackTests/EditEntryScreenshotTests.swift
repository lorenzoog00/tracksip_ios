import SwiftUI
import Testing
@testable import siptrack

/// Draws the sheet that edits a logged drink as it is before its rebuild into
/// `edit-entry/before/` of the `screenshots` artifact, one screen tall.
@Suite(.serialized)
@MainActor
struct EditEntryScreenshotTests {
    @Test func rendersEveryState() async throws {
        let store = DataStore.shared
        let held = store.holdsWrites
        store.holdsWrites = true
        defer { store.holdsWrites = held }

        let now = Date()
        let state = AppState()
        state.events = [NightEvent(id: "shot-edit", startTime: now.addingTimeInterval(-3 * 3600),
                                   drivingMode: false, createdAt: now)]
        let entry = DrinkEntry(id: "shot-ipa", eventId: "shot-edit", drinkTypeId: "ipa",
                               timestamp: now.addingTimeInterval(-3600), quantity: 2, comment: "Strong pour")
        let page = AnyView(EditEntryView(entry: entry, onDelete: {}).environmentObject(state))
        try await ScreenshotRig.shoot([("typical", page)], into: "edit-entry/before") { view, text, scene in
            try await ScreenshotRig.draw(
                view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                height: ScreenshotRig.phoneHeight, in: scene)
        }
    }
}
