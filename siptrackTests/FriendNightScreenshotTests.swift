import Foundation
import SwiftUI
import Testing
@testable import siptrack

/// A friend's night: its screen, live, with no drinks and gone, and its card on their
/// profile, live and ended. Also what the summary says, without a picture.
@Suite(.serialized)
@MainActor
struct FriendNightScreenshotTests {
    static let now = Date(timeIntervalSince1970: 1_766_000_000)
    static let ana = FriendsSamples.profile("anapaula", name: "Ana Paula", color: "#C7B8FF")
    static let ben = FriendsSamples.profile("benja", color: "#8FD3FF")

    /// Two and a half hours out: five drinks, the BAC rising to about 0.09%.
    static func night(live: Bool, drinks: Bool = true) -> SharedNight {
        let start = now.addingTimeInterval(-2.5 * 3600)
        let samples: [Double] = (0..<31).map { drinks ? max(0, 0.09 * sin(Double($0) / 30 * .pi * 0.9)) : 0 }
        let list: [SharedDrink] = drinks ? [
            SharedDrink(name: "Beer", icon: "beer", at: start.addingTimeInterval(600)),
            SharedDrink(name: "Beer", icon: "beer", at: start.addingTimeInterval(2400)),
            SharedDrink(name: "Margarita", icon: "cocktail", at: start.addingTimeInterval(4800)),
            SharedDrink(name: "Red wine", icon: "wine", at: start.addingTimeInterval(6000)),
            SharedDrink(name: "Tequila shot", icon: "shot", at: start.addingTimeInterval(7800)),
        ] : []
        return SharedNight(startedAt: start, endedAt: live ? nil : now.addingTimeInterval(-1800),
                           lastDrinkAt: list.last?.at ?? start, expiresAt: now.addingTimeInterval(20 * 3600),
                           samples: samples, drinks: list)
    }

    static func summary(_ profile: FriendProfile = ana, live: Bool, drinks: Bool = true) -> FriendNightSummary {
        FriendNightSummary(FeedItem(profile: profile, night: night(live: live, drinks: drinks)), now: now)
    }

    @Test func rendersTheScreenAndTheCard() async throws {
        // The screen scrolls: its first screenful, in its navigation bar.
        try await ScreenshotRig.shoot([
            ("live", AnyView(FriendNightContent(night: Self.summary(live: true)))),
            ("no-drinks", AnyView(FriendNightContent(night: Self.summary(Self.ben, live: false, drinks: false)))),
            ("gone", AnyView(FriendNightContent(night: nil))),
        ], into: "friend-night/after") { view, text, scene in
            try await ScreenshotRig.draw(
                NavigationStack { view.navigationTitle("@anapaula").navigationBarTitleDisplayMode(.inline) }
                    .frame(width: ScreenshotRig.width).background(DSColor.background)
                    .environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                height: ScreenshotRig.phoneHeight, in: scene)
        }
        try await ScreenshotRig.shoot([
            ("card-live", AnyView(FriendNightCard(night: Self.summary(live: true), open: {}).padding(DSSpacing.m))),
            ("card-ended", AnyView(FriendNightCard(night: Self.summary(Self.ben, live: false), open: {})
                .padding(DSSpacing.m))),
        ], into: "friend-night/after")
    }

    @Test func theCardSaysHowTheNightWent() {
        let live = Self.summary(live: true)
        #expect(live.status == "Live · 2h 30m")
        #expect(live.ended == nil)
        #expect(live.chips.map(\.text) == ["Beer ×2", "Margarita", "Red wine", "+1"])
        #expect(live.chips.last?.symbol == nil)
        #expect(live.lastDrink == "Last: Tequila shot · 20m ago")
        #expect(live.drinks.count == 5)
        #expect(live.chart != nil)

        let ended = Self.summary(live: false)
        #expect(ended.status == "Ended 30m ago · 2h 0m")
        #expect(ended.ended == "ended 30m ago")
        #expect(ended.duration == "2h 0m")
        #expect(ended.bac == ended.peak)
        #expect(ended.spoken.hasPrefix("@anapaula, peak "))

        let dry = Self.summary(live: false, drinks: false)
        #expect(dry.chips.isEmpty)
        #expect(dry.lastDrink == nil)
        #expect(dry.chart == nil)
    }
}
