//
//  CoachGoalsDrinksScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws Coach, Goals and Drinks for a look without a device, each page at the default text
/// size and at a large accessibility one, from hand-made reports, nights, goals and drinks.
/// Each page is a content view on plain values, so nothing here builds app state or calls
/// the network. The PNGs land in `build/screenshots/coach/after/`, uploaded with the
/// `screenshots` artifact; the first run of the pull request drew today's screens into
/// `coach/before/` under the same names. Only a missing image fails; how they look is for
/// a person.
@Suite(.serialized)
@MainActor
struct CoachGoalsDrinksScreenshotTests {
    private static let width: CGFloat = 375
    private static let folder = "after"

    private static let sizes: [(name: String, text: DynamicTypeSize, height: CGFloat)] = [
        ("default", .large, 1500),
        ("ax3", .accessibility3, 3200),
    ]

    @Test func rendersCoachGoalsAndDrinks() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let pages = Self.pages()
        #expect(pages.count == 15)
        for page in pages {
            for size in Self.sizes {
                let screen = NavigationStack(path: .constant([0])) {
                    Color.clear
                        .navigationDestination(for: Int.self) { _ in page.view }
                }
                .frame(width: Self.width, height: size.height)
                .background(Color.black)
                .environment(\.dynamicTypeSize, size.text)
                .preferredColorScheme(.dark)
                let image = try await Self.render(AnyView(screen), height: size.height, in: scene)
                try Self.save(image, as: "\(page.name)-\(size.name).png", in: directory)
            }
        }
    }

    // MARK: - Pages

    private static func coach(_ reports: [CoachReport]? = nil, generating: String? = nil,
                              failed: Set<String> = [], enabled: Bool = true) -> CoachSnapshot {
        CoachSnapshot.make(
            reports: reports ?? CoachSamples.reports, events: CoachSamples.events, generatingIds: generating.map { [$0] } ?? [], failedIds: failed,
            showsCalories: true, reportsEnabled: enabled,
            facts: { event in
                let drinks = CoachSamples.entries.filter { $0.eventId == event.id }.reduce(0) { $0 + $1.quantity }
                return CoachSnapshot.NightFacts(drinks: drinks, peak: event.id == "wedding" ? 0.094 : 0.070)
            }
        )
    }

    private static var goalRows: [GoalRow] {
        CoachSamples.challenges.map {
            GoalRow(ChallengeUtils.progress(challenge: $0, events: CoachSamples.events, entries: CoachSamples.entries, foods: [],
                                            drinkTypes: DrinkType.mergedWith(custom: CoachSamples.custom),
                                            profile: UserProfile()))
        }
    }

    private static func goals(_ rows: [GoalRow]) -> AnyView {
        AnyView(GoalsContent(active: rows.filter { $0.tone == .active }, history: rows.filter { $0.tone != .active },
                             suggestions: GoalFormat.suggestions(showsCalories: true), onCreate: {}, onPick: { _ in }, onDelete: { _ in }))
    }

    private static func drinks(highlights: Bool = false) -> AnyView {
        AnyView(DrinksContent(
            rows: DrinkRowItem.rows(DrinkType.mergedWith(custom: CoachSamples.custom), filter: .all,
                                    favorites: ["beer", "custom-paloma"], showsCalories: true),
            filter: .constant(.all), highlightsCalories: highlights, actions: .inert
        ))
    }

    private static func form(_ existing: DrinkType?, query: String = "", lookup: DrinkLookupStatus = .idle,
                             note: String? = nil, highlights: Bool = false) -> AnyView {
        AnyView(DrinkFormContent(
            values: .constant(DrinkFormValues(existing: existing)), query: .constant(query), lookup: lookup,
            note: note, isNew: existing == nil, showsCalories: true, highlightsCalories: highlights,
            onAutofill: {}, onCancel: {}, onSave: {}
        ))
    }

    private static func pages() -> [(name: String, view: AnyView)] {
        let snapshot = coach()
        let pastNights = CoachSamples.events.filter { $0.endTime != nil }
            .sorted { $0.startTime > $1.startTime }
            .map { ComparisonNight($0) }
        let weeklyOnly = CoachSamples.reports.filter { $0.type == .weekly }
        return [
            ("coach-weekly", AnyView(CoachContent(snapshot: snapshot, tab: .constant(.weekly), actions: .inert))),
            ("coach-comparison", AnyView(CoachContent(snapshot: snapshot, tab: .constant(.comparison),
                                                      actions: .inert))),
            ("coach-new-comparison", AnyView(NewComparisonContent(
                nights: pastNights, pick: .constant(ComparisonPick(a: "wedding", b: "night-out")),
                onCancel: {}, onCompare: {}))),
            ("goals", goals(goalRows)),
            ("goals-empty", goals([])),
            ("drinks", drinks()),
            ("drink-edit", form(CoachSamples.custom[1])),
            ("drink-new", form(nil)),
            // New pictures, with no "before": states today's tests could not reach.
            ("coach-earlier-report", AnyView(CoachReportPage(item: snapshot.weekly[1], actions: .inert))),
            ("coach-writing-and-failed", AnyView(CoachContent(
                snapshot: coach(weeklyOnly, generating: "w-49", failed: ["m-11"], enabled: false),
                tab: .constant(.weekly), actions: .inert))),
            ("coach-monthly-failed", AnyView(CoachContent(
                snapshot: coach(failed: ["m-11"]), tab: .constant(.monthly), actions: .inert))),
            ("coach-comparison-empty", AnyView(CoachContent(
                snapshot: coach(weeklyOnly), tab: .constant(.comparison), actions: .inert))),
            ("goals-new", AnyView(CreateGoalContent(showsCalories: true, onCancel: {}, onStart: { _, _ in }))),
            ("drinks-guided", drinks(highlights: true)),
            ("drink-new-filled", form(nil, query: "paloma", lookup: .failed("The lookup is not available right now."),
                                      highlights: true)),
        ]
    }

    // MARK: - Drawing

    private final class ShotWindow: UIWindow {
        override var safeAreaInsets: UIEdgeInsets { .zero }
    }

    /// The tallest slice drawn at once: a taller window draws nothing at 3x.
    private static let sliceHeight: CGFloat = 1600

    /// A screen of a fixed height, drawn a slice at a time and joined.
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

    private static func draw(_ content: AnyView, height: CGFloat, in scene: UIWindowScene) async throws -> UIImage {
        let hosting = UIHostingController(rootView: content)
        hosting.safeAreaRegions = []
        hosting.view.backgroundColor = .black
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)

        let window = ShotWindow(windowScene: scene)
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
        print("COACH-SHOT \(folder)/\(name) \(Int(image.size.width))x\(Int(image.size.height))")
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
            .appendingPathComponent("coach", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("coach-shots", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

// MARK: - Sample data

/// Hand-made reports, nights, goals and drinks, shared by the pictures and the logic tests.
@MainActor
enum CoachSamples {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: Nights

    static func night(_ id: String, _ name: String?, start: Date, hours: Double) -> NightEvent {
        NightEvent(id: id, userId: nil, name: name, startTime: start, endTime: start.addingTimeInterval(hours * 3600),
                   drivingMode: false, bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
    }

    /// Four past nights to compare, and the nights behind the goals: one this week (six
    /// drinks, under a goal of ten) and one last week (seven drinks, over a goal of four).
    static var events: [NightEvent] {
        let now = Date()
        return [
            night("wedding", "Wedding", start: date(2026, 12, 5, 21, 10), hours: 5.5),
            night("night-out", nil, start: date(2026, 12, 8, 22, 0), hours: 2.2),
            night("dinner", "Dinner at Rosetta", start: date(2026, 11, 27, 20, 30), hours: 3),
            night("birthday", "Ana's birthday", start: date(2026, 11, 21, 21, 0), hours: 4.5),
            night("this-week", "Friday drinks", start: now.addingTimeInterval(-26 * 3600), hours: 3),
            night("last-week", "Office party", start: now.addingTimeInterval(-8 * 86_400), hours: 4),
        ]
    }

    static var entries: [DrinkEntry] {
        func drinks(_ event: String, _ type: String, _ count: Int) -> [DrinkEntry] {
            (0..<count).map {
                DrinkEntry(id: "\(event)-\($0)", eventId: event, drinkTypeId: type, timestamp: Date(), quantity: 1,
                           comment: nil, volumeOverrideMl: nil, abvOverride: nil)
            }
        }
        return drinks("this-week", "beer", 6) + drinks("last-week", "margarita", 7)
            + drinks("wedding", "champagne", 7) + drinks("night-out", "beer", 4)
    }

    // MARK: Goals

    /// In progress (this week), met (a dry week that ended with no drinks) and broken (a
    /// night over four drinks, last week).
    static var challenges: [Challenge] {
        let now = Date()
        let week = ChallengeUtils.weekBounds(for: now)
        let lastWeek = ChallengeUtils.weekBounds(for: now.addingTimeInterval(-7 * 86_400))
        let longAgo = ChallengeUtils.weekBounds(for: now.addingTimeInterval(-400 * 86_400))
        return [
            Challenge(id: "g-week", type: .maxDrinksPerWeek, target: 10, startDate: week.start,
                      endDate: week.end.addingTimeInterval(86_399), createdAt: week.start, completed: false),
            Challenge(id: "g-month", type: .maxNightsPerMonth, target: 4, startDate: week.start,
                      endDate: now.addingTimeInterval(20 * 86_400), createdAt: week.start, completed: false),
            Challenge(id: "g-dry", type: .dryWeek, target: 0, startDate: longAgo.start,
                      endDate: longAgo.end, createdAt: longAgo.start, completed: false),
            Challenge(id: "g-night", type: .maxDrinksPerNight, target: 4, startDate: lastWeek.start,
                      endDate: lastWeek.end, createdAt: lastWeek.start, completed: false),
        ]
    }

    // MARK: Drinks

    static let custom: [DrinkType] = [
        DrinkType(id: "custom-paloma", name: "Paloma", defaultVolumeMl: 300, defaultAbv: 8.0, caloriesPerServing: 190,
                  isPreset: false, icon: "sunny", colorHex: "#FF6B81", defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "custom-carajillo", name: "Carajillo (house recipe, double shot)", defaultVolumeMl: 120,
                  defaultAbv: 17.5, caloriesPerServing: 230, isPreset: false, icon: "cup", colorHex: nil,
                  defaultDrinkingDurationMinutes: 15),
    ]

    // MARK: Coach

    static let weeklyText = """
    HEALTH CONTEXT: Two nights this week, six drinks in all. Your peak stayed under 0.08% both times, and the \
    48 minutes between drinks gave your liver room to keep up.

    NUTRITION & METABOLISM: About 920 calories came from drinks, most of them from the margaritas on Friday. \
    Eating before you went out slowed the rise of your level.

    BEHAVIORAL INSIGHT: You logged water on both nights, a first for you, and both nights ended before 1 AM, \
    80 minutes earlier than your usual.

    OVERALL SYNTHESIS: A lighter week, and your slowest pace yet. Keep the water and the early finish; they are \
    doing most of the work.
    """

    static let olderWeeklyText = """
    HEALTH CONTEXT: One long night, nine drinks over five hours, with a peak near 0.11%.

    BEHAVIORAL INSIGHT: The first three drinks came in under an hour.

    OVERALL SYNTHESIS: A heavy start set the tone. Slow the first hour and the rest follows.
    """

    static let monthlyText = """
    HEALTH CONTEXT: Seven nights in November, two more than October.

    OVERALL SYNTHESIS: More nights, but shorter ones, and a lower average peak.
    """

    static let comparisonText = """
    HEALTH CONTEXT: Both nights reached a similar pace, a drink every 45 minutes. The wedding peaked at \
    0.094%, the night out at 0.070%.

    BEHAVIORAL INSIGHT: The wedding ran three hours longer, and that is where the gap comes from: the same \
    speed, kept up for longer.

    OVERALL SYNTHESIS: Same pace, very different nights. Length, not speed, made the difference.
    """

    static var reports: [CoachReport] {
        [
            CoachReport(id: "w-49", type: .weekly, periodStart: date(2026, 11, 30), periodEnd: date(2026, 12, 7),
                        report: weeklyText, createdAt: date(2026, 12, 7, 9), eventAId: nil, eventBId: nil),
            CoachReport(id: "w-48", type: .weekly, periodStart: date(2026, 11, 23), periodEnd: date(2026, 11, 30),
                        report: olderWeeklyText, createdAt: date(2026, 11, 30, 9), eventAId: nil, eventBId: nil),
            CoachReport(id: "m-11", type: .monthly, periodStart: date(2026, 11, 1), periodEnd: date(2026, 12, 1),
                        report: monthlyText, createdAt: date(2026, 12, 1, 9), eventAId: nil, eventBId: nil),
            CoachReport(id: "c-1", type: .comparison, periodStart: date(2026, 12, 5), periodEnd: date(2026, 12, 8),
                        report: comparisonText, createdAt: date(2026, 12, 9, 10), eventAId: "wedding",
                        eventBId: "night-out"),
            CoachReport(id: "c-0", type: .comparison, periodStart: date(2026, 11, 21), periodEnd: date(2026, 11, 27),
                        report: comparisonText, createdAt: date(2026, 11, 28, 10), eventAId: "dinner",
                        eventBId: "birthday"),
        ]
    }
}
