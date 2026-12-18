//
//  NightsScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws every state of the Nights screen for a look without a device, each at the default
/// text size and at a large accessibility one. Each state is `NightsContent` with hand-made
/// values, so nothing here builds an `AppState` or touches Firebase. The PNGs land in
/// `build/screenshots/nights/`, uploaded with the `screenshots` artifact. Only a missing
/// image fails; how they look is for a person, against the mockup.
@Suite(.serialized)
@MainActor
struct NightsScreenshotTests {
    private static let width: CGFloat = 375
    /// Taller than any page; a page that reports more is drawn cut.
    private static let maxHeight: CGFloat = 6000

    private static let sizes: [(name: String, text: DynamicTypeSize)] = [
        ("default", .large),
        ("ax3", .accessibility3),
    ]

    @Test func rendersEveryStateOfTheNightsScreen() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let pages = Self.pages()
        #expect(pages.count == 8)
        for page in pages {
            for size in Self.sizes {
                let image = try await Self.render(page.view, text: size.text, in: scene)
                try Self.save(image, as: "\(page.name)-\(size.name).png", in: directory)
            }
        }
    }

    // MARK: - Nights

    /// Tuesday 8 December 2026, 22:00 UTC.
    private static let tuesday = Date(timeIntervalSince1970: 1_796_767_200)

    private static func night(_ id: String, _ name: String?, daysAgo: Int, hours: Double = 4) -> NightEvent {
        let start = tuesday.addingTimeInterval(-Double(daysAgo) * 86_400)
        return NightEvent(id: id, name: name, startTime: start,
                          endTime: start.addingTimeInterval(hours * 3_600),
                          drivingMode: false, createdAt: start)
    }

    private static let nights: [NightEvent] = [
        night("n1", nil, daysAgo: 0),
        night("n2", "Dinner", daysAgo: 1, hours: 2.5),
        night("n3", "Wedding", daysAgo: 3, hours: 7),
        night("n4", "Rooftop", daysAgo: 6, hours: 0.75),
    ]

    private static let drinks: [String: Int] = ["n1": 2, "n2": 4, "n3": 9, "n4": 1]

    private static let longNights: [NightEvent] = [
        night("l1", "Cumpleaños de Fernanda en la terraza del Hotel Condesa", daysAgo: 0, hours: 11),
        night("l2", "Bachelor party", daysAgo: 2, hours: 26),
        night("l3", "Wednesday", daysAgo: 6),
    ]

    private static let longDrinks: [String: Int] = ["l1": 128, "l2": 104, "l3": 1]

    private static func date(_ night: NightEvent) -> String {
        AppDates.formatter("EEE d MMM").string(from: night.startTime)
    }

    private static func statLines(drinks: Int, peak: String, calories: String?, out: String) -> [NightCardStat] {
        var lines = [
            NightCardStat(value: "\(drinks)", label: drinks == 1 ? "drink" : "drinks"),
            NightCardStat(value: peak, label: "peak BAC"),
        ]
        if let calories { lines.append(NightCardStat(value: calories, label: "cal")) }
        lines.append(NightCardStat(value: out, label: "out"))
        return lines
    }

    private static let stats: [String: [NightCardStat]] = [
        "n1": statLines(drinks: 2, peak: "0.031", calories: "310", out: "4h 0m"),
        "n2": statLines(drinks: 4, peak: "0.062", calories: "720", out: "2h 30m"),
        "n3": statLines(drinks: 9, peak: "0.148", calories: "1,640", out: "7h 0m"),
        "n4": statLines(drinks: 1, peak: "–", calories: "150", out: "45m"),
        "l1": statLines(drinks: 128, peak: "0.312", calories: "18,240", out: "11h 0m"),
        "l2": statLines(drinks: 104, peak: "0.287", calories: "14,905", out: "26h 0m"),
        "l3": statLines(drinks: 1, peak: "0.012", calories: nil, out: "4h 0m"),
    ]

    // MARK: - Pages

    private static func ring(_ period: RingPeriod = .week, _ metric: RingMetric = .drinks,
                             value: Double, nights: Int, days: Int = 7, out: Int,
                             range: String = "") -> NightsPeriodHero {
        NightsPeriodHero(
            values: NightsRingValues(period: period, metric: metric, value: value, nights: nights,
                                     days: days, share: Double(out) / Double(max(1, days)),
                                     rangeText: range, metricChoices: RingMetric.allCases),
            onChoosePeriod: { _ in }, onSwipeToPeriod: { _ in }, onChooseMetric: { _ in },
            onPickRange: {}
        )
    }

    /// A photo for the photos face: no file, only colour.
    private static func photo(_ size: CGSize) -> some View {
        LinearGradient(colors: [DSColor.water, DSColor.accent, DSColor.danger],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .frame(width: size.width, height: size.height)
    }

    /// How a page draws each night's card.
    private enum Faces {
        case drinks([String: Int])
        case stats
        /// The first night with photos, the rest with their drinks.
        case photosFirst([String: Int])
    }

    private static func card(_ night: NightEvent, _ size: CGSize, _ faces: Faces, first: String) -> AnyView {
        switch faces {
        case .drinks(let counts):
            return AnyView(NightCard(date: date(night), name: night.displayName,
                                     face: .drinks(counts[night.id] ?? 0), size: size))
        case .stats:
            return AnyView(NightCard(date: date(night), name: night.displayName,
                                     face: .stats(stats[night.id] ?? []), size: size))
        case .photosFirst(let counts):
            guard night.id == first else {
                return AnyView(NightCard(date: date(night), name: night.displayName,
                                         face: .drinks(counts[night.id] ?? 0), size: size))
            }
            return AnyView(NightCard(date: date(night), name: night.displayName,
                                     face: .photos(count: 5, showing: 1), size: size) {
                photo(size)
            })
        }
    }

    private static func screen<Notices: View>(signedIn: Bool = true, nights: [NightEvent] = [],
                                              active: Bool = false, mode: NightCardMode = .photos,
                                              coachHasNews: Bool = false, greeting: String = "Hey, Lorenzo",
                                              hero: NightsPeriodHero, faces: Faces = .stats,
                                              @ViewBuilder notices: () -> Notices) -> AnyView {
        let first = nights.first?.id ?? ""
        return AnyView(NightsContent(
            isSignedIn: signedIn, nights: nights, hasActiveNight: active,
            cardMode: .constant(mode), coachHasNews: coachHasNews,
            header: { NightsHeader(date: "Tuesday, Dec 8", greeting: greeting) },
            notices: notices,
            hero: { hero },
            card: { night, size in card(night, size, faces, first: first) }
        ))
    }

    private static let live = NightsActiveNight(
        name: "Night Out", bac: 0.064, stageName: "Tipsy",
        stageColor: IntoxicationStage.stage(for: 0.064).color, drinks: 3,
        elapsed: FriendNightFormat.duration(80 * 60)
    )

    private static let longLive = NightsActiveNight(
        name: "Cumpleaños de Fernanda en la terraza del Hotel Condesa", bac: 0.287,
        stageName: "Very Drunk", stageColor: IntoxicationStage.stage(for: 0.287).color,
        drinks: 104, elapsed: FriendNightFormat.duration((26 * 60 + 5) * 60)
    )

    private static func pages() -> [(name: String, view: AnyView)] {
        var pages: [(name: String, view: AnyView)] = []

        // A new account: nothing tracked, nothing running.
        pages.append(("no-nights", screen(greeting: "Hey", hero: ring(value: 0, nights: 0, out: 0)) {
            EmptyView()
        }))

        pages.append(("photos-mode", screen(nights: nights, mode: .photos,
                                            hero: ring(value: 16, nights: 4, out: 4),
                                            faces: .drinks(drinks)) {
            EmptyView()
        }))

        pages.append(("stats-mode", screen(nights: nights, mode: .stats, coachHasNews: true,
                                           hero: ring(.twoWeeks, .peakBAC, value: 0.0803, nights: 4,
                                                      days: 14, out: 4),
                                           faces: .stats) {
            EmptyView()
        }))

        // The first card plays its photos; the others have none.
        pages.append(("photo-card", screen(nights: nights, mode: .photos,
                                           hero: ring(.month, .nights, value: 4, nights: 4, days: 30, out: 4),
                                           faces: .photosFirst(drinks)) {
            EmptyView()
        }))

        pages.append(("night-in-progress", screen(nights: nights, active: true,
                                                  hero: ring(value: 19, nights: 5, out: 4),
                                                  faces: .drinks(drinks)) {
            NightsActiveNightCard(night: live)
        }))

        // The longest names and numbers: a running night of 26 hours, a three-digit count,
        // a custom range with five-digit calories, and an update to install.
        pages.append(("long-values", screen(nights: longNights, active: true, mode: .photos,
                                            coachHasNews: true, greeting: "Hey, Maximiliano Alejandro",
                                            hero: ring(.custom, .calories, value: 33_295, nights: 3,
                                                       days: 90, out: 3, range: "9 Sep – 8 Dec"),
                                            faces: .drinks(longDrinks)) {
            NightsActiveNightCard(night: longLive)
            NightsUpdateBanner(version: "1.0.29", storeURL: AppStoreUpdate.productURL) {}
        }))

        pages.append(("long-values-stats", AnyView(VStack(spacing: 0) {
            screen(nights: longNights, mode: .stats, hero: ring(value: 233, nights: 3, out: 3),
                   faces: .stats) {
                EmptyView()
            }
            NightsSyncBanner(onRetry: {})
        })))

        pages.append(("signed-out", screen(signedIn: false, greeting: "Hey",
                                           hero: ring(value: 0, nights: 0, out: 0)) {
            EmptyView()
        }))

        return pages
    }

    // MARK: - Drawing

    private final class FlatWindow: UIWindow {
        override var safeAreaInsets: UIEdgeInsets { .zero }
    }

    /// Where the page ended up inside the navigation stack.
    private final class Placed {
        var frame: CGRect = .zero
    }

    /// What the window has past the page's own height: the stack keeps some for itself.
    private static let slack: CGFloat = 400

    /// The page at its own height, on the app's background. It is drawn inside a navigation
    /// stack that knows the app's routes, as on the Nights tab: a link with nowhere to go
    /// draws as a disabled one. The stack does not give the page the whole window, so the
    /// window is taller than the page, the page keeps its own height, and the picture is
    /// the part of the window the page says it is in.
    private static func render(_ page: AnyView, text: DynamicTypeSize,
                               in scene: UIWindowScene) async throws -> UIImage {
        let content = page
            .frame(width: width, alignment: .topLeading)
            .background(DSColor.background)
        let measuring = UIHostingController(rootView: content
            .environment(\.dynamicTypeSize, text)
            .preferredColorScheme(.dark))
        measuring.safeAreaRegions = []
        let fitted = measuring.sizeThatFits(in: CGSize(width: width, height: 10_000)).height
        let height = fitted.isFinite && fitted >= 1 ? min(fitted.rounded(.up), maxHeight) : maxHeight
        let placed = Placed()
        let hosting = UIHostingController(rootView: NavigationStack {
            content
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { frame in
                    placed.frame = frame
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(DSColor.background)
                .ignoresSafeArea()
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { _ in EmptyView() }
        }
        // The ring draws itself in on appearing; the picture wants it drawn.
        .transaction { $0.animation = nil }
        .environment(\.dynamicTypeSize, text)
        .preferredColorScheme(.dark))
        hosting.safeAreaRegions = []
        hosting.view.backgroundColor = .black
        let windowBounds = CGRect(x: 0, y: 0, width: width, height: height + slack)

        let window = FlatWindow(windowScene: scene)
        window.frame = windowBounds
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
        // Longer than the ring's own animation, should it run after all.
        try await Task.sleep(for: .milliseconds(1_500))
        window.layoutIfNeeded()

        // The page's own word on where it is; the bare measure if it never said.
        let reported = placed.frame.height >= 1
        let top = reported ? placed.frame.minY : 0
        let drawn = reported ? min(placed.frame.height.rounded(.up), maxHeight) : height
        print("NIGHTS-PLACED top \(top) height \(drawn) measured \(height) reported \(reported)")
        let bounds = CGRect(x: 0, y: 0, width: width, height: drawn)

        let format = UIGraphicsImageRendererFormat()
        format.scale = min(scene.screen.scale, 2)
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: windowBounds.offsetBy(dx: 0, dy: -top), afterScreenUpdates: true)
        }
    }

    private static func save(_ image: UIImage, as name: String, in directory: URL) throws {
        let png = try #require(image.pngData(), "\(name): no PNG")
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        print("NIGHTS-SHOT \(name) \(Int(image.size.width))x\(Int(image.size.height))")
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
            .appendingPathComponent("nights", isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("nights-shots", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

/// The small rules of the Nights screen that need no picture.
struct NightsContentTests {
    @Test func theGreetingUsesTheFirstNameThenTheUsername() {
        #expect(NightsHeader.greeting(name: "Lorenzo Orozco", username: "lalo") == "Hey, Lorenzo")
        #expect(NightsHeader.greeting(name: nil, username: "lalo") == "Hey, lalo")
        #expect(NightsHeader.greeting(name: nil, username: nil) == "Hey")
    }

    @Test func aRunningNightSaysHowLongItHasRun() {
        // The running night, its card on Nights, the Summary and the PDF all write it so.
        #expect(FriendNightFormat.duration(0) == "0m")
        #expect(FriendNightFormat.duration(59 * 60 + 59) == "59m")
        #expect(FriendNightFormat.duration(80 * 60) == "1h 20m")
        #expect(FriendNightFormat.duration(2 * 3600) == "2h 0m")
        #expect(FriendNightFormat.duration(-5 * 60) == "0m")
    }

    @Test func theRingNeverDrawsLessThanNothingOrMoreThanItself() {
        #expect(DSRingLayout.filled(-0.2) == 0)
        #expect(DSRingLayout.filled(0.5) == 0.5)
        #expect(DSRingLayout.filled(3) == 1)
        #expect(DSRingLayout.filled(.nan) == 0)
    }

    @Test func aCardSaysWhatATapDoes() {
        #expect(NightCardFace.photos(count: 3, showing: 0).accessibilityHint == "Plays the night's photos")
        #expect(NightCardFace.drinks(2).accessibilityHint == "Opens the night")
        #expect(NightCardFace.stats([]).accessibilityHint == "Opens the night")
    }
}
