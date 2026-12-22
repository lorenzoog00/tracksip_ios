//
//  StatsScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws Stats (All time, Monthly, Compare) and the Calendar for a look without a device, at
/// the default text size and at a large accessibility one. The screens read app state, so
/// each page fills an `AppLifecycle` with hand-made nights placed before today: several nights
/// over ten weeks, a heavy week last week and a quiet one this week, and no nights at all.
/// The PNGs land in `build/screenshots/stats/<stage>/`, uploaded with the `screenshots`
/// artifact. Only a missing image fails; how they look is for a person.
@Suite(.serialized)
@MainActor
struct StatsScreenshotTests {
    /// Which side of the rebuild these pictures show.
    private static let stage = "after"
    private static let width: CGFloat = 375

    private static let sizes: [(name: String, text: DynamicTypeSize, height: CGFloat)] = [
        ("default", .large, 2000),
        ("ax3", .accessibility3, 4800),
    ]

    @Test func rendersStatsCompareAndTheCalendar() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let full = await StatsFixture.appState(empty: false)
        let empty = await StatsFixture.appState(empty: true)
        let pages: [(name: String, shot: Shot, state: AppLifecycle)] = [
            ("all-time", .allTime, full),
            ("monthly", .monthly, full),
            ("compare-months", .compare(.lastMonth, .thisMonth), full),
            ("compare-weeks", .compare(.lastWeek, .thisWeek), full),
            ("calendar-night", .calendar(selected: StatsFixture.day(StatsFixture.heavyNightDaysAgo)), full),
            ("calendar-quiet-day", .calendar(selected: StatsFixture.day(StatsFixture.quietDayDaysAgo)), full),
            ("empty-all-time", .allTime, empty),
            ("empty-monthly", .monthly, empty),
            ("empty-compare", .compare(.lastMonth, .thisMonth), empty),
            ("empty-calendar", .calendar(selected: nil), empty),
        ]
        for page in pages {
            for size in Self.sizes {
                let screen = NavigationStack(path: .constant([0])) {
                    Color.clear
                        .navigationDestination(for: Int.self) { _ in Self.screen(page.shot) }
                }
                .environment(page.state.nightStore)
                .environment(page.state.drinkCatalog)
                .environment(page.state.profileStore)
                .frame(width: Self.width, height: size.height)
                .environment(\.dynamicTypeSize, size.text)
                .preferredColorScheme(.dark)
                let image = try await Self.render(AnyView(screen), height: size.height, in: scene)
                try Self.save(image, as: "\(page.name)-\(size.name).png", in: directory)
            }
        }
    }

    // MARK: - Screens

    private enum Shot {
        case allTime
        case monthly
        case compare(ComparePeriod, ComparePeriod)
        /// The month of `selected`, or this month, with that day open.
        case calendar(selected: Date?)
    }

    /// The one place that names the screens.
    private static func screen(_ shot: Shot) -> AnyView {
        switch shot {
        case .allTime:
            AnyView(StatsScreen(tab: .allTime))
        case .monthly:
            AnyView(StatsScreen(tab: .monthly))
        case .compare(let a, let b):
            AnyView(StatsScreen(tab: .compare, comparing: (a, b)))
        case .calendar(let selected):
            AnyView(CalendarScreen(month: selected ?? Date(), selectedDay: selected))
        }
    }

    // MARK: - Drawing

    private final class FlatWindow: UIWindow {
        override var safeAreaInsets: UIEdgeInsets { .zero }
    }

    /// The screen at a fixed height, drawn a slice at a time: a window much taller than a
    /// screen draws nothing.
    private static func render(_ content: AnyView, height: CGFloat, in scene: UIWindowScene) async throws -> UIImage {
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

    private static let sliceHeight: CGFloat = 1600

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
        try await Task.sleep(for: .milliseconds(600))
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
        print("STATS-SHOT \(stage)/\(name) \(Int(image.size.width))x\(Int(image.size.height))")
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
            .appendingPathComponent("stats", isDirectory: true)
            .appendingPathComponent(stage, isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("stats-shots", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

/// Hand-made nights, placed by how many days before today they started, since the screens
/// count from today.
@MainActor
enum StatsFixture {
    static let userId = "stats-shot-user"

    /// A heavy night last week, opened on the calendar.
    static let heavyNightDaysAgo = 8
    /// A day with no night, opened on the calendar.
    static let quietDayDaysAgo = 2

    private static let nights: [(daysAgo: Int, name: String?, drinks: [String])] = [
        // This week: quiet.
        (1, nil, ["beer"]),
        (3, "Dinner", ["red-wine", "red-wine"]),
        // Last week: heavy.
        (6, "Friday drinks", ["ipa", "ipa", "tequila", "ipa", "mezcal", "ipa"]),
        (heavyNightDaysAgo, "Lalo's 30th birthday at the rooftop bar downtown",
         ["beer", "beer", "tequila", "tequila", "margarita", "beer", "tequila", "mezcal", "beer"]),
        (9, nil, ["beer", "beer", "margarita", "beer"]),
        // The weeks before.
        (13, "Wedding", ["champagne", "red-wine", "red-wine", "tequila", "red-wine", "tequila", "beer"]),
        (15, nil, ["beer", "beer", "beer"]),
        (20, "Game night", ["ipa", "ipa", "ipa", "ipa"]),
        (22, nil, ["margarita", "margarita", "beer"]),
        (27, "Concert", ["beer", "beer", "beer", "tequila", "beer"]),
        (29, nil, ["white-wine", "white-wine"]),
        (34, "Office party", ["champagne", "champagne", "vodka", "vodka", "beer", "beer"]),
        (36, nil, ["beer", "beer"]),
        (41, "Birthday", ["tequila", "tequila", "beer", "beer", "beer", "margarita"]),
        (48, nil, ["red-wine", "red-wine", "red-wine"]),
        (55, "Beach day", ["light-beer", "light-beer", "light-beer", "light-beer", "light-beer"]),
        (62, nil, ["mojito", "mojito"]),
        (70, "Reunion", ["whiskey", "whiskey", "beer", "beer"]),
    ]

    /// Midnight at the start of the day `daysAgo` days before today.
    static func day(_ daysAgo: Int) -> Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today
    }

    static func appState(empty: Bool) async -> AppLifecycle {
        let state = TestApp().state
        // The account's first value arrives on the main run loop after `init`; it would
        // replace the one set here.
        try? await Task.sleep(for: .milliseconds(300))
        state.session.currentUserId = userId
        state.drinkCatalog.customDrinkTypes = []
        state.profileStore.userProfile = UserProfile()
        state.nightStore.waterEntries = []
        state.nightStore.foodEntries = []
        var events: [NightEvent] = []
        var entries: [DrinkEntry] = []
        if !empty {
            for (index, night) in nights.enumerated() {
                let start = day(night.daysAgo).addingTimeInterval(21 * 3600)
                let id = "stats-night-\(index)"
                let length = max(2 * 3600, Double(night.drinks.count) * 35 * 60 + 30 * 60)
                events.append(NightEvent(
                    id: id, userId: userId, name: night.name, startTime: start,
                    endTime: start.addingTimeInterval(length), drivingMode: false, bacLimit: nil,
                    notes: nil, aiReport: nil, createdAt: start
                ))
                for (position, drink) in night.drinks.enumerated() {
                    entries.append(DrinkEntry(
                        id: "\(id)-\(position)", eventId: id, drinkTypeId: drink,
                        timestamp: start.addingTimeInterval(Double(position) * 35 * 60),
                        quantity: 1, comment: nil, volumeOverrideMl: nil, abvOverride: nil
                    ))
                }
            }
        }
        state.nightStore.entries = entries
        state.nightStore.events = events
        return state
    }
}
