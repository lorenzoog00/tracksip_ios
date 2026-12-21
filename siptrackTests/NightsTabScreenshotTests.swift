//
//  NightsTabScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws the whole Nights tab from app state, signed in, with three past nights this week
/// and one running with four drinks, into `build/screenshots/nights-tab/before/`.
@Suite(.serialized)
@MainActor
struct NightsTabScreenshotTests {
    @Test func rendersTheOldTab() async throws {
        let firebase = FirebaseManager.shared
        let wasSignedIn = firebase.isSignedIn
        firebase.isSignedIn = true
        defer { firebase.isSignedIn = wasSignedIn }
        let state = await Self.appState()
        let tab = NavigationStack {
            HomeView()
        }
        .environmentObject(state)
        .environmentObject(firebase)
        .environmentObject(FriendsStore(appState: state))
        .environment(state.nightStore)
        .environment(state.profileStore)
        .environment(state.reports)
        .environment(state.coach)
        .environment(Router())
        try await ScreenshotRig.shoot([("tab", AnyView(tab))], into: "nights-tab/before") { view, text, scene in
            try await ScreenshotRig.draw(view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                                         height: ScreenshotRig.phoneHeight * 1.6, in: scene, settle: .seconds(1))
        }
    }

    static let uid = "shot-nights-user"
    static let now = Date()

    /// Signed in as `uid` once the session has started up, which clears the account first.
    static func appState() async -> AppState {
        let state = AppState()
        try? await Task.sleep(for: .seconds(1))
        state.currentUserId = uid
        state.userProfile.countryCode = "MX"
        func night(_ id: String, _ name: String?, hoursAgo: Double, length: Double?) -> NightEvent {
            let start = now.addingTimeInterval(-hoursAgo * 3600)
            return NightEvent(id: id, userId: uid, name: name, startTime: start,
                              endTime: length.map { start.addingTimeInterval($0 * 3600) },
                              drivingMode: false, bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
        }
        state.events = [
            night("shot-live", "Rooftop", hoursAgo: 2, length: nil),
            night("shot-a", "Dinner", hoursAgo: 26, length: 3),
            night("shot-b", nil, hoursAgo: 50, length: 4),
        ]
        let drinks: [(String, Int)] = [("shot-live", 4), ("shot-a", 3), ("shot-b", 2)]
        state.entries = drinks.flatMap { id, count in
            let start = state.events.first { $0.id == id }!.startTime
            return (0..<count).map {
                DrinkEntry(id: "\(id)-\($0)", eventId: id, drinkTypeId: "beer",
                           timestamp: start.addingTimeInterval(Double($0) * 1500 + 300), quantity: 1,
                           comment: nil, volumeOverrideMl: nil, abvOverride: nil)
            }
        }
        state.waterEntries = []
        state.foodEntries = []
        state.liveNight.bacTick = now
        UserDefaults.standard.set(RingPeriod.week.rawValue, forKey: "home.ringPeriod")
        UserDefaults.standard.set(RingMetric.drinks.rawValue, forKey: "home.ringMetric")
        UserDefaults.standard.set(NightCardMode.stats.rawValue, forKey: "home.nightCards")
        return state
    }
}
