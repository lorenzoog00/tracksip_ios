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
/// default text size and at a large accessibility one. Each night is made by hand and drawn
/// through `NightProgressSnapshot.make`, at a fixed moment. The PNGs land in
/// `build/screenshots/active-night/`, uploaded with the `screenshots` artifact. Only a missing
/// image fails; how they look is for a person.
@Suite(.serialized)
@MainActor
struct ActiveNightScreenshotTests {
    private static let width: CGFloat = 375
    /// Taller than any page; a page that reports more is drawn cut.
    private static let maxHeight: CGFloat = 6000
    /// An iPhone's screen height, without its status bar and home indicator.
    private static let phoneHeight: CGFloat = 760
    private static let prefix = "activeshot-"

    private static let sizes: [(name: String, text: DynamicTypeSize)] = [
        ("default", .large),
        ("ax3", .accessibility3),
    ]

    @Test func rendersEveryKindOfNight() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let pages = Self.pages()
        #expect(pages.count == 3)
        for page in pages {
            for size in Self.sizes {
                let image = try await Self.render(page.view, text: size.text, in: scene)
                try Self.save(image, as: "after-\(page.name)-\(size.name).png", in: directory)
            }
        }
    }

    /// The real sheet, from app state, as a phone shows it: under its bar, at an iPhone's size.
    @Test func rendersTheSheetFromAppState() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let state = Self.appStateWithNight()
        defer { Self.removeSaved() }
        for size in Self.sizes {
            let sheet = NightStatsSheet(eventId: Self.liveId)
                .environmentObject(state)
                .frame(width: Self.width, height: Self.phoneHeight)
                .environment(\.dynamicTypeSize, size.text)
                .preferredColorScheme(.dark)
            let image = try await Self.draw(AnyView(sheet), height: Self.phoneHeight, in: scene)
            try Self.save(image, as: "after-sheet-\(size.name).png", in: directory)
        }
    }

    // MARK: - Nights

    /// Sat 5 Dec, 9:10 PM, in the simulator's own time zone, so the times read as written.
    private static func time(_ hours: Double) -> Date {
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 12
        parts.day = 5
        parts.hour = 21
        parts.minute = 10
        let start = Calendar.current.date(from: parts) ?? Date(timeIntervalSince1970: 1_796_500_000)
        return start.addingTimeInterval(hours * 3600)
    }

    private static var profile: UserProfile {
        var profile = UserProfile()
        profile.weightKg = 80
        profile.sex = .male
        profile.birthYear = 1990
        return profile
    }

    private static func night(_ id: String, at start: Date, driving: Bool = false) -> NightEvent {
        NightEvent(id: id, userId: nil, name: "Rooftop", startTime: start, endTime: nil,
                   drivingMode: driving, bacLimit: nil, targetBAC: nil, notes: nil, aiReport: nil,
                   createdAt: start, stomachState: nil, stomachStateTimestamp: nil)
    }

    private static func drink(_ id: String, _ type: String, at time: Date, on night: String,
                              quantity: Int = 1) -> DrinkEntry {
        DrinkEntry(id: id, eventId: night, drinkTypeId: type, timestamp: time, quantity: quantity,
                   comment: nil, volumeOverrideMl: nil, abvOverride: nil)
    }

    /// The night's snapshot at `now`, as the sheet makes it.
    private static func snapshot(_ event: NightEvent, drinks: [DrinkEntry], water: [WaterEntry] = [],
                                 now: Date) -> NightProgressSnapshot {
        let review = NightReview(event: event, entries: drinks, waters: water, foods: [],
                                 drinkTypes: DrinkType.presets, profile: profile, previousEvents: [], now: now)
        let log = NightLog(event: event, entries: review.entries, water: review.waters, food: review.foods)
        return NightProgressSnapshot.make(
            review: review,
            currentBAC: BACCalculator.currentBAC(
                entries: log.entries, waterEntries: log.water, drinkTypes: DrinkType.presets, profile: profile,
                eventStart: event.startTime, stomachState: log.stomachState,
                stomachStateTimestamp: log.stomachStateTimestamp, foodEntries: log.food, asOf: now
            ),
            drinkTypes: DrinkType.presets, profile: profile, now: now
        )
    }

    /// Driving: four drinks, a round of two among them, and a water, 2h 40m in.
    private static var driving: NightProgressSnapshot {
        let id = "driving"
        return snapshot(
            night(id, at: time(0), driving: true),
            drinks: [
                drink("d1", "beer", at: time(0.15), on: id),
                drink("d2", "beer", at: time(0.75), on: id),
                drink("d3", "margarita", at: time(1.5), on: id),
                drink("d4", "tequila", at: time(2.25), on: id, quantity: 2),
            ],
            water: [WaterEntry(id: "w1", eventId: id, timestamp: time(1.1), volumeMl: 250)],
            now: time(2 + 40.0 / 60)
        )
    }

    /// Half an hour in, two drinks close together: still rising, the peak ahead.
    private static var rising: NightProgressSnapshot {
        let id = "rising"
        return snapshot(
            night(id, at: time(0)),
            drinks: [
                drink("r1", "red-wine", at: time(0.1), on: id),
                drink("r2", "red-wine", at: time(0.45), on: id),
            ],
            now: time(0.5)
        )
    }

    /// Just started, nothing logged.
    private static var nothingYet: NightProgressSnapshot {
        snapshot(night("empty", at: time(0)), drinks: [], now: time(0.2))
    }

    private static func pages() -> [(name: String, view: AnyView)] {
        [
            ("driving", AnyView(NightProgressContent(snapshot: driving, actions: .inert))),
            ("rising", AnyView(NightProgressContent(snapshot: rising, actions: .inert))),
            ("nothing-yet", AnyView(NightProgressContent(snapshot: nothingYet, actions: .inert))),
        ]
    }

    // MARK: - App state, for the real sheet

    private static let liveId = prefix + "night"

    /// Started 2h 40m ago: four drinks and a water; still drinking.
    private static func appStateWithNight() -> AppState {
        let now = Date()
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        let state = AppState()
        state.currentUserId = nil
        state.customDrinkTypes = []
        state.userProfile = profile
        state.activeWarnings = []
        state.events = [NightEvent(
            id: liveId, userId: nil, name: "Rooftop", startTime: ago(160), endTime: nil,
            drivingMode: true, bacLimit: nil, targetBAC: nil, notes: nil, aiReport: nil,
            createdAt: ago(160), stomachState: nil, stomachStateTimestamp: nil
        )]
        state.entries = [
            drink(prefix + "d1", "beer", at: ago(150), on: liveId),
            drink(prefix + "d2", "beer", at: ago(115), on: liveId),
            drink(prefix + "d3", "margarita", at: ago(70), on: liveId),
            drink(prefix + "d4", "tequila", at: ago(25), on: liveId),
        ]
        state.waterEntries = [WaterEntry(id: prefix + "w1", eventId: liveId, timestamp: ago(90), volumeMl: 250)]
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

    /// The page at its own height, on the app's background.
    private static func render(_ page: AnyView, text: DynamicTypeSize,
                               in scene: UIWindowScene) async throws -> UIImage {
        let content = page
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .topLeading)
            .background(DSColor.background)
            .environment(\.dynamicTypeSize, text)
            .preferredColorScheme(.dark)
        let measuring = UIHostingController(rootView: content)
        measuring.safeAreaRegions = []
        let fitted = measuring.sizeThatFits(in: CGSize(width: width, height: 10_000)).height
        let height = fitted.isFinite && fitted >= 1 ? min(fitted.rounded(.up), maxHeight) : maxHeight

        // A window much taller than a screen draws nothing (at 3x it passes the layer size
        // limit), so a tall page is drawn a slice at a time and the slices are joined.
        var slices: [UIImage] = []
        var top: CGFloat = 0
        while top < height {
            let sliceHeight = min(Self.sliceHeight, height - top)
            let slice = content
                .frame(height: height, alignment: .top)
                .offset(y: -top)
                .frame(height: sliceHeight, alignment: .top)
                .clipped()
            slices.append(try await draw(AnyView(slice), height: sliceHeight, in: scene))
            top += sliceHeight
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = slices.first?.scale ?? 2
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            var y: CGFloat = 0
            for slice in slices {
                slice.draw(at: CGPoint(x: 0, y: y))
                y += slice.size.height
            }
        }
    }

    /// The tallest slice drawn at once.
    private static let sliceHeight: CGFloat = 1600

    /// One slice of a page, in a window of its own size.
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
        try await Task.sleep(for: .milliseconds(500))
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
