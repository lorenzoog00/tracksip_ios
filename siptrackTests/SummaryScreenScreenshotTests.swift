//
//  SummaryScreenScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws a past night's whole Summary from app state, its toolbar included, into
/// `build/screenshots/summary-screen/after/`.
@Suite(.serialized)
@MainActor
struct SummaryScreenScreenshotTests {
    @Test func rendersTheScreen() async throws {
        let state = Self.appState()
        let screen = NavigationStack {
            SummaryScreen(eventId: Self.night.id)
        }
        .environment(state.nightStore)
        .environment(state.profileStore)
        .environment(state.reports)
        .environment(state.drinkCatalog)
        .environment(NightActions.inert)
        .environment(SettingsEnvironment.inert)
        .environment(NightStoryStore(storage: DataStore.shared, photos: { _ in [] }))
        .environment(Router())
        try await ScreenshotRig.shoot([("night", AnyView(screen))], into: "summary-screen/after") { view, text, scene in
            try await ScreenshotRig.draw(view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                                         height: ScreenshotRig.phoneHeight * 2, in: scene, settle: .seconds(1))
        }
    }

    static let night: NightEvent = {
        let start = Date().addingTimeInterval(-30 * 3600)
        return NightEvent(id: "shot-summary", name: "Rooftop", startTime: start,
                          endTime: start.addingTimeInterval(5 * 3600), drivingMode: false,
                          notes: "Great night", createdAt: start)
    }()

    static func appState() -> AppLifecycle {
        let state = AppLifecycle()
        state.nightStore.events = [night]
        state.nightStore.entries = ["beer", "beer", "margarita", "tequila", "beer"].enumerated().map {
            DrinkEntry(id: "summary\($0.offset)", eventId: night.id, drinkTypeId: $0.element,
                       timestamp: night.startTime.addingTimeInterval(Double($0.offset) * 2400 + 600), quantity: 1,
                       comment: nil, volumeOverrideMl: nil, abvOverride: nil)
        }
        state.nightStore.waterEntries = [WaterEntry(id: "summary-w", eventId: night.id,
                                         timestamp: night.startTime.addingTimeInterval(5000), volumeMl: 250)]
        state.nightStore.foodEntries = []
        return state
    }
}
