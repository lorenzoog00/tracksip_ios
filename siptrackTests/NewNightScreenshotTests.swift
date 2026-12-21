//
//  NewNightScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws the New Night sheet and the "Night over" screen at the default text size and at
/// AX3, into `build/screenshots/new-night/before/`: the old views, for the rebuild to be
/// compared against.
@Suite(.serialized)
@MainActor
struct NewNightScreenshotTests {
    @Test func rendersTheOldViews() async throws {
        let free = Self.appState(active: false)
        let busy = Self.appState(active: true)
        let pages: [ScreenshotRig.Page] = [
            ("new-night", AnyView(Self.newNight(free))),
            ("new-night-active", AnyView(Self.newNight(busy))),
            ("night-over", AnyView(NightOverView(summary: Self.summary(how: .you), glassStart: nil,
                                                 onSeeNight: {}, onDone: {}))),
            ("night-over-quiet", AnyView(NightOverView(summary: Self.summary(how: .quiet), glassStart: nil,
                                                       onSeeNight: {}, onDone: {}))),
        ]
        try await ScreenshotRig.shoot(pages, into: "new-night/before") { view, text, scene in
            try await ScreenshotRig.draw(view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                                         height: ScreenshotRig.phoneHeight, in: scene, settle: .seconds(4.5))
        }
    }

    private static func newNight(_ state: AppState) -> some View {
        CreateEventView()
            .environmentObject(state)
            .environment(state.profileStore)
            .environment(state.nightStore)
            .environment(Router())
    }

    private static let now = Date()

    private static let night = NightEvent(id: "shot-over", name: "Rooftop", startTime: now.addingTimeInterval(-4 * 3600),
                                          endTime: now, drivingMode: false, createdAt: now.addingTimeInterval(-4 * 3600))

    private static func summary(how: NightEnding.How) -> NightOverSummary {
        let entries = ["beer", "beer", "margarita", "tequila", "beer"].enumerated().map {
            DrinkEntry(id: "over\($0.offset)", eventId: night.id, drinkTypeId: $0.element,
                       timestamp: night.startTime.addingTimeInterval(Double($0.offset) * 2400 + 600), quantity: 1,
                       comment: nil, volumeOverrideMl: nil, abvOverride: nil)
        }
        let review = NightReview(event: night, entries: entries, waters: [], foods: [],
                                 drinkTypes: DrinkType.presets, profile: UserProfile(), previousEvents: [], now: now)
        return NightOverSummary(how: how, review: review, bacNow: review.bac(at: now), now: now)
    }

    private static func appState(active: Bool) -> AppState {
        let state = AppState()
        state.currentUserId = nil
        state.userProfile.countryCode = "MX"
        state.userProfile.incognitoByDefault = false
        state.events = active
            ? [NightEvent(id: "shot-live", userId: nil, name: nil, startTime: now.addingTimeInterval(-3600), endTime: nil,
                          drivingMode: false, bacLimit: nil, notes: nil, aiReport: nil, createdAt: now)]
            : []
        return state
    }
}
