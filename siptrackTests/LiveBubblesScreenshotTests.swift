//
//  LiveBubblesScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws the friends' bubbles (live with their BAC, ended with "ended 2h") and the half
/// sheet a tap opens, for a look without a device. The PNGs land in
/// `build/screenshots/bubbles/`, uploaded with the `screenshots` artifact. Only a
/// missing image fails; how they look is for a person.
@Suite(.serialized)
@MainActor
struct LiveBubblesScreenshotTests {
    private static let now = Date()

    @Test func rendersBubblesAndTheNightSheet() async throws {
        let connected = await ScreenshotFiles.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try ScreenshotFiles.directory("bubbles")
        let items = [
            Self.item("ana", "#7C5CFF", startedMinutesAgo: 95, endedMinutesAgo: nil, peak: 0.062),
            Self.item("diego", "#30D158", startedMinutesAgo: 40, endedMinutesAgo: nil, peak: 0.021),
            Self.item("sofia_m", "#FF6B6B", startedMinutesAgo: 200, endedMinutesAgo: nil, peak: 0.105),
            Self.item("marco", "#F0A830", startedMinutesAgo: 400, endedMinutesAgo: 130, peak: 0.04),
            Self.item("lu", "#40AAFF", startedMinutesAgo: 600, endedMinutesAgo: 300, peak: 0.03),
        ]
        for text in [DynamicTypeSize.large, .accessibility3] {
            let size = text == .large ? "default" : "ax3"
            let row = VStack {
                LiveNowRow(items: items, now: Self.now) { _ in }
                    .padding(.horizontal, 16)
                    .padding(.top, 24)
                Spacer()
            }
            .background(AppColors.background)
            .environment(\.dynamicTypeSize, text)
            .preferredColorScheme(.dark)
            try Self.save(try await Self.render(row, height: 260, in: scene),
                          as: "bubbles-row-375-\(size).png", in: directory)

            let sheet = FriendNightPeekSheet(item: items[0]) {}
                .environment(\.dynamicTypeSize, text)
                .preferredColorScheme(.dark)
            try Self.save(try await Self.render(sheet, height: 900, in: scene),
                          as: "bubbles-sheet-375-\(size).png", in: directory)
        }
    }

    private static func item(_ username: String, _ color: String, startedMinutesAgo: Double,
                             endedMinutesAgo: Double?, peak: Double) -> FeedItem {
        let start = now.addingTimeInterval(-startedMinutesAgo * 60)
        let end = endedMinutesAgo.map { now.addingTimeInterval(-$0 * 60) }
        let last = end ?? now.addingTimeInterval(-10 * 60)
        // A rise to the peak and a slow fall, every 5 minutes from the start.
        let count = Int(((end ?? now).timeIntervalSince(start) / SharedNight.sampleInterval).rounded(.up)) + 2
        let samples = (0..<count).map { i -> Double in
            let t = Double(i) / Double(max(count - 1, 1))
            return max(0, peak * (t < 0.4 ? t / 0.4 : 1 - (t - 0.4) * 0.6))
        }
        let drinks = ["Beer", "Margarita", "Beer", "Tequila"].enumerated().map { index, name in
            SharedDrink(name: name, icon: name == "Beer" ? "beer-outline" : "wine-outline",
                        at: start.addingTimeInterval(Double(index + 1) * 15 * 60))
        }
        let night = SharedNight(startedAt: start, endedAt: end, lastDrinkAt: last,
                                expiresAt: (end ?? now).addingTimeInterval(SharedNight.lifetime),
                                samples: samples, drinks: drinks)
        return FeedItem(profile: FriendProfile(uid: username, username: username, photoURL: nil, avatarColor: color),
                        night: night)
    }

    // MARK: - Drawing

    private static func render<Content: View>(_ content: Content, height: CGFloat,
                                              in scene: UIWindowScene) async throws -> UIImage {
        try await ScreenshotFiles.render(content, size: CGSize(width: 375, height: height), in: scene)
    }

    private static func save(_ image: UIImage, as name: String, in directory: URL) throws {
        try ScreenshotFiles.save(image, as: name, in: directory, tag: "BUBBLES")
    }
}
