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
/// AX3, into `build/screenshots/new-night/after/`, and checks the night the sheet starts.
@Suite(.serialized)
@MainActor
struct NewNightScreenshotTests {
    @Test func rendersEveryState() async throws {
        var driving = NewNightDraft()
        driving.drivingMode = true
        var manual = driving
        manual.useCountryLimit = false
        var ceiling = NewNightDraft()
        ceiling.targetBAC = 0.065
        ceiling.stomachState = .snack
        ceiling.name = "Friday Rooftop"
        let pages: [ScreenshotRig.Page] = [
            ("new-night", Self.newNight(.mexico, NewNightDraft())),
            ("new-night-driving", Self.newNight(.mexico, driving)),
            ("new-night-driving-manual", Self.newNight(.mexico, manual)),
            ("new-night-no-country", Self.newNight(NewNightContent.Model(), driving)),
            ("new-night-ceiling", Self.newNight(.mexico, ceiling)),
            ("new-night-active", Self.newNight(.init(country: NewNightContent.Model.mexico.country, hasActiveNight: true), NewNightDraft())),
            ("new-night-guided", Self.newNight(.init(country: NewNightContent.Model.mexico.country, isGuided: true), NewNightDraft())),
            ("night-over", AnyView(NightOverContent(summary: Self.summary(how: .you), glassStart: nil,
                                                    onSeeNight: {}, onDone: {}))),
            ("night-over-quiet", AnyView(NightOverContent(summary: Self.summary(how: .quiet), glassStart: nil,
                                                          onSeeNight: {}, onDone: {}))),
        ]
        try await ScreenshotRig.shoot(pages, into: "new-night/after") { view, text, scene in
            try await ScreenshotRig.draw(view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                                         height: ScreenshotRig.phoneHeight, in: scene, settle: .seconds(4.5))
        }
    }

    @Test func aDrivingNightWarnsAtTheCountrysLimitUnlessOneIsPicked() {
        var draft = NewNightDraft()
        #expect(draft.start(countryLimit: 0.05).bacLimit == nil, "Not driving: no limit")
        draft.drivingMode = true
        draft.manualLimit = 0.02
        #expect(draft.start(countryLimit: 0.05).bacLimit == 0.05)
        #expect(draft.start(countryLimit: nil).bacLimit == 0.02, "No country: the one picked")
        draft.useCountryLimit = false
        #expect(draft.start(countryLimit: 0.05).bacLimit == 0.02)
    }

    @Test func aNightWithNoNameHasNone() {
        var draft = NewNightDraft()
        #expect(draft.start(countryLimit: nil).name == nil)
        draft.name = "Rooftop"
        #expect(draft.start(countryLimit: nil).name == "Rooftop")
    }

    @Test func theProfileSeedsTheLimitEachTimeAndIncognitoOnce() {
        var profile = UserProfile()
        profile.countryCode = "MX"
        profile.incognitoByDefault = true
        var draft = NewNightDraft()
        draft.seed(from: profile, firstTime: true)
        #expect(draft.incognito)
        #expect(draft.manualLimit == LegalBACLimits.find("MX")?.limit(for: profile.driverType))
        draft.incognito = false
        profile.countryCode = nil
        profile.bacLimit = 0.03
        draft.seed(from: profile, firstTime: false)
        #expect(!draft.incognito, "Not reset on the way back from the limit's page")
        #expect(draft.manualLimit == 0.03)
    }

    @Test func theCeilingSnapsToItsNotchesAndTurnsOffAtTheStart() {
        #expect(NightCeilingMeter.ceiling(at: 0) == nil)
        #expect(NightCeilingMeter.ceiling(at: 0.01) == nil)
        #expect(NightCeilingMeter.ceiling(at: 0.025) == 0.005)
        #expect(NightCeilingMeter.ceiling(at: 1.4) == 0.2)
    }

    // MARK: - Pages

    private static func newNight(_ model: NewNightContent.Model, _ draft: NewNightDraft) -> AnyView {
        AnyView(NavigationStack {
            NewNightContent(model: model, draft: .constant(draft),
                            actions: NewNightContent.Actions(changeCountry: {}, start: {}))
                .navigationTitle("New Night")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") {} }
                }
        })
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
}

private extension NewNightContent.Model {
    static let mexico = NewNightContent.Model(country: Country(
        flag: "🇲🇽", name: "Mexico", driver: "General", driverIcon: "car.fill", limit: "0.08%",
        isZeroTolerance: false, note: nil))
}
