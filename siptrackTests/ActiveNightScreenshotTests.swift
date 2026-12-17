//
//  ActiveNightScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws the night in progress ("How am I going?") for a look without a device, at the
/// default text size and at a large accessibility one. The PNGs land in
/// `build/screenshots/active-night/`, uploaded with the `screenshots` artifact. Only a
/// missing image fails; how they look is for a person.
@Suite(.serialized)
@MainActor
struct ActiveNightScreenshotTests {
    private static let width: CGFloat = 375
    /// As tall as a window can be drawn at 3x; the sheet scrolls, so a longer one is cut.
    private static let height: CGFloat = 2600
    private static let prefix = "activeshot-"

    private static let sizes: [(name: String, text: DynamicTypeSize)] = [
        ("default", .large),
        ("ax3", .accessibility3),
    ]

    /// Today's sheet, before its rebuild, from a night in an app state.
    @Test func rendersTheSheetBeforeItsRebuild() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let state = Self.appStateWithNight()
        defer { Self.removeSaved() }
        for size in Self.sizes {
            let sheet = NightStatsSheet(eventId: Self.eventId)
                .environmentObject(state)
                .frame(width: Self.width, height: Self.height)
                .environment(\.dynamicTypeSize, size.text)
                .preferredColorScheme(.dark)
            let image = try await Self.draw(AnyView(sheet), height: Self.height, in: scene)
            try Self.save(image, as: "before-\(size.name).png", in: directory)
        }
    }

    // MARK: - Night

    private static let eventId = prefix + "night"

    /// Started 2h 40m ago: four drinks, a water, a snack; still drinking.
    private static func appStateWithNight() -> AppState {
        let now = Date()
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        func drink(_ n: Int, _ type: String, _ minutes: Double) -> DrinkEntry {
            DrinkEntry(id: prefix + "d\(n)", eventId: eventId, drinkTypeId: type, timestamp: ago(minutes),
                       quantity: 1, comment: nil, volumeOverrideMl: nil, abvOverride: nil)
        }
        var profile = UserProfile()
        profile.weightKg = 80
        profile.sex = .male
        profile.birthYear = 1990

        let state = AppState()
        state.currentUserId = nil
        state.customDrinkTypes = []
        state.userProfile = profile
        state.activeWarnings = []
        state.events = [NightEvent(
            id: eventId, userId: nil, name: "Rooftop", startTime: ago(160), endTime: nil,
            drivingMode: true, bacLimit: nil, targetBAC: nil, notes: nil, aiReport: nil,
            createdAt: ago(160), stomachState: nil, stomachStateTimestamp: nil
        )]
        state.entries = [
            drink(1, "beer", 150), drink(2, "beer", 115), drink(3, "margarita", 70), drink(4, "tequila", 25),
        ]
        state.waterEntries = [WaterEntry(id: prefix + "w1", eventId: eventId, timestamp: ago(90), volumeMl: 250)]
        state.foodEntries = []
        state.undoEntry = nil
        state.undoWaterEntry = nil
        state.bacTick = now
        return state
    }

    /// Takes this suite's logs back out of the app's files.
    private static func removeSaved() {
        let ds = DataStore.shared
        ds.saveEntries(ds.loadEntries().filter { !$0.eventId.hasPrefix(prefix) })
        ds.saveWaterEntries(ds.loadWaterEntries().filter { !$0.eventId.hasPrefix(prefix) })
        ds.saveFoodEntries(ds.loadFoodEntries().filter { !$0.eventId.hasPrefix(prefix) })
    }

    // MARK: - Drawing

    private final class FlatWindow: UIWindow {
        override var safeAreaInsets: UIEdgeInsets { .zero }
    }

    private static func draw(_ content: AnyView, height: CGFloat, in scene: UIWindowScene) async throws -> UIImage {
        let hosting = UIHostingController(rootView: content)
        hosting.safeAreaRegions = []
        hosting.view.backgroundColor = .black
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)

        let window = FlatWindow(windowScene: scene)
        window.frame = bounds
        window.backgroundColor = .black
        window.overrideUserInterfaceStyle = .dark
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
        window.rootViewController = hosting
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(800))
        window.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = min(scene.screen.scale, 2)
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
    }

    private static func save(_ image: UIImage, as name: String, in directory: URL) throws {
        let png = try #require(image.pngData(), "\(name): no PNG")
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        print("ACTIVE-NIGHT-SHOT \(name) \(Int(image.size.width))x\(Int(image.size.height))")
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
            .appendingPathComponent("screenshots", isDirectory: true)
            .appendingPathComponent("active-night", isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("active-night-shots", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
