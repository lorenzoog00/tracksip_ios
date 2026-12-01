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
/// `build/paywall-shots/bubbles/`, uploaded with the `paywall-shots` artifact. Only a
/// missing image fails; how they look is for a person.
@Suite(.serialized)
@MainActor
struct LiveBubblesScreenshotTests {
    private static let now = Date()

    @Test func rendersBubblesAndTheNightSheet() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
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
        let bounds = CGRect(x: 0, y: 0, width: 375, height: height)
        let window = UIWindow(windowScene: scene)
        window.frame = bounds
        window.overrideUserInterfaceStyle = .dark
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
        window.rootViewController = UIHostingController(rootView: content)
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(1200))
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = scene.screen.scale
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
    }

    private static func save(_ image: UIImage, as name: String, in directory: URL) throws {
        let png = try #require(image.pngData(), "\(name): no PNG")
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        print("BUBBLES-SHOT \(name)")
        #expect(!png.isEmpty)
    }

    private static func windowScene() async -> UIWindowScene? {
        for _ in 0..<50 {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let active = scenes.first(where: { $0.activationState == .foregroundActive }) {
                return active
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    private static func outputDirectory() throws -> URL {
        #if targetEnvironment(simulator)
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("build", isDirectory: true)
            .appendingPathComponent("paywall-shots", isDirectory: true)
            .appendingPathComponent("bubbles", isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("bubbles-shots", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
