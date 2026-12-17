import Foundation
import SipTrackActivityKit
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws the Live Activity's Lock Screen card in the states a night goes through, for a look
/// without a device. The PNGs land in `build/screenshots/live-activity/`. The Dynamic Island
/// and the Watch can only be drawn by the system, so they are not here.
@Suite(.serialized)
@MainActor
struct LiveActivityScreenshotTests {
    private static let now = Date()
    private static let quickDrinks = [
        SipTrackActivityAttributes.QuickDrink(id: "beer", name: "Beer", symbol: "mug.fill"),
        SipTrackActivityAttributes.QuickDrink(id: "wine", name: "Red Wine", symbol: "wineglass.fill"),
        SipTrackActivityAttributes.QuickDrink(id: "gin", name: "Gin & Tonic", symbol: "takeoutbag.and.cup.and.straw.fill"),
    ]

    @Test func rendersTheLockScreenCard() async throws {
        let connected = await ScreenshotFiles.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try ScreenshotFiles.directory("live-activity")
        let states: [(name: String, state: SipTrackActivityAttributes.ContentState)] = [
            ("started", Self.state(bac: 0, drinks: 0)),
            ("drinking", Self.state(bac: 0.064, drinks: 3, hydration: -2,
                                    drink: ("Red Wine", "wineglass.fill", Self.now.addingTimeInterval(-6 * 60)))),
            ("photo-nudge", Self.state(bac: 0.031, drinks: 2, hydration: 1,
                                       drink: ("Beer", "mug.fill", Self.now.addingTimeInterval(-2 * 60)),
                                       nudgeUntil: Self.now.addingTimeInterval(10 * 60))),
            ("just-added", Self.state(bac: 0.118, drinks: 6, hydration: 0, action: "Gin & Tonic added")),
        ]
        for entry in states {
            let card = LiveActivityLockScreen(state: entry.state, eventName: "Friday night")
                .frame(width: 361)
                .background(Glance.background)
                .preferredColorScheme(.dark)
            let image = try await ScreenshotFiles.render(card, size: CGSize(width: 361, height: 180), in: scene)
            try ScreenshotFiles.save(image, as: "lock-\(entry.name).png", in: directory, tag: "LIVE-ACTIVITY")
        }
    }

    @Test func glancesWordANightAsTheAppDoes() {
        #expect(Glance.bac(0.0644) == "0.064")
        #expect(Glance.drinks(1) == "1 drink")
        #expect(Glance.drinks(3) == "3 drinks")
        #expect(Glance.hydration(2) == "+2")
        #expect(Glance.hydration(0) == "0")
        #expect(Glance.hydration(-1) == "-1")
    }

    private static func state(bac: Double, drinks: Int, hydration: Int? = nil,
                              drink: (name: String, symbol: String, at: Date)? = nil,
                              action: String? = nil, nudgeUntil: Date? = nil) -> SipTrackActivityAttributes.ContentState {
        let stage = IntoxicationStage.stage(for: bac)
        return SipTrackActivityAttributes.ContentState(
            bac: bac, drinkCount: drinks, stageName: stage.name, stageColorHex: stage.colorHex,
            elapsedMinutes: 75, eventId: "shot-night", quickDrinks: quickDrinks,
            hydrationBalance: hydration,
            currentDrinkName: drink?.name, currentDrinkSymbol: drink?.symbol,
            currentDrinkStartedAt: drink?.at, currentDrinkMinutes: drink == nil ? nil : 20,
            actionText: action, photoNudgeUntil: nudgeUntil)
    }
}
