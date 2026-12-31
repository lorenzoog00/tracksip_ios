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
/// values, so nothing here builds an `AppLifecycle` or touches Firebase. The PNGs land in
/// `build/screenshots/nights/`, uploaded with the `screenshots` artifact. Only a missing
/// image fails; how they look is for a person, against the mockup.
@Suite(.serialized)
@MainActor
struct NightsScreenshotTests {
    @Test func rendersEveryStateOfTheNightsScreen() async throws {
        let pages = Self.pages()
        #expect(pages.count == 8)
        try await ScreenshotRig.shoot(pages, into: "nights") { view, text, scene in
            try await Self.render(view, text: text, in: scene)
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

    private static let drinks: [String: Int] = ["n1": 2, "n2": 4, "n3": 9, "n4": 0]

    private static let longNights: [NightEvent] = [
        night("l1", "Cumpleaños de Fernanda en la terraza del Hotel Condesa", daysAgo: 0, hours: 11),
        night("l2", "Bachelor party", daysAgo: 2, hours: 26),
        night("l3", "Wednesday", daysAgo: 6),
    ]

    private static let longDrinks: [String: Int] = ["l1": 128, "l2": 104, "l3": 1]

    private static func date(_ night: NightEvent) -> String {
        AppDates.formatter("EEE d MMM").string(from: night.startTime)
    }

    /// Each night's drinks, calories and time out; its peak is its own curve's.
    private static let numbers: [String: (drinks: Int, calories: String?, out: String)] = [
        "n1": (2, "310", "4h 0m"), "n2": (4, "720", "2h 30m"), "n3": (9, "1,640", "7h 0m"), "n4": (0, "0", "45m"),
        "l1": (128, "18,240", "11h 0m"), "l2": (104, "14,905", "26h 0m"), "l3": (1, nil, "4h 0m"),
    ]

    private static func statLines(_ night: NightEvent) -> [NightCardStat] {
        guard let number = numbers[night.id] else { return [] }
        let peak = store.peakBAC(for: night)
        var lines = [
            NightCardStat(value: "\(number.drinks)", label: number.drinks == 1 ? "drink" : "drinks"),
            NightCardStat(value: peak > 0 ? BACFormat.text(peak) : "–", label: "peak BAC", level: peak > 0 ? peak : nil),
        ]
        if let calories = number.calories { lines.append(NightCardStat(value: calories, label: "cal")) }
        lines.append(NightCardStat(value: number.out, label: "out"))
        return lines
    }

    /// What was drunk each night and when, in minutes from its start, for `store`.
    private static let logged: [String: [(drink: String, minute: Double)]] = [
        "n1": [("beer", 10), ("beer", 80)],
        "n2": [("red-wine", 15), ("red-wine", 60), ("margarita", 110), ("beer", 150)],
        "n3": [("champagne", 20), ("mezcal", 50), ("beer", 80), ("mezcal", 120), ("paloma", 170), ("mezcal", 220),
               ("beer", 260), ("mezcal", 300), ("carajillo", 380)],
        "l1": [("beer", 10), ("tequila", 40), ("tequila", 70), ("beer", 100), ("tequila", 140), ("tequila", 180),
               ("tequila", 220), ("tequila", 260), ("beer", 320), ("tequila", 360), ("tequila", 400)],
        "l2": [("beer", 30), ("beer", 90), ("margarita", 160), ("beer", 700), ("tequila", 760), ("beer", 820)],
        "l3": [("beer", 30)],
    ]

    /// The nights in the app's own store, which works out every curve and peak on the cards.
    /// The birthday starts with doubles, so one night reaches Danger.
    private static let store: NightStore = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nights-shots-\(UUID().uuidString)")
        let store = NightStore(storage: DataStore(directory: folder))
        store.events = nights + longNights
        store.entries = store.events.flatMap { night in
            (logged[night.id] ?? []).enumerated().map { index, item in
                DrinkEntry(id: "\(night.id)-\(index)", eventId: night.id, drinkTypeId: item.drink,
                           timestamp: night.startTime.addingTimeInterval(item.minute * 60),
                           quantity: night.id == "l1" && index < 5 ? 2 : 1)
            }
        }
        return store
    }()

    private static func curve(_ night: NightEvent) -> BACPath { store.curve(for: night) }

    /// The average the ring shows for these nights, from the same peaks as their cards.
    private static func averagePeak(_ nights: [NightEvent]) -> Double {
        RingMetric.peakBAC.value(of: nights.map { NightNumbers(peakBAC: store.peakBAC(for: $0)) })
    }

    // MARK: - Pages

    private static func ring(_ period: RingPeriod = .week, _ metric: RingMetric = .drinks,
                             value: Double, of nights: [NightEvent], count: Int? = nil, days: Int = 7,
                             range: String = "") -> NightsPeriodHero {
        NightsPeriodHero(
            values: NightsRingValues(period: period, metric: metric, value: value, nights: count ?? nights.count,
                                     days: days, share: share(nights, days: days),
                                     rangeText: range, metricChoices: RingMetric.allCases),
            onChoosePeriod: { _ in }, onSwipeToPeriod: { _ in }, onChooseMetric: { _ in },
            onPickRange: {}
        )
    }

    /// The share of the period's days with one of a page's nights, as the app works it out.
    private static func share(_ nights: [NightEvent], days: Int) -> Double {
        Double(Set(nights.map { Calendar.current.startOfDay(for: $0.startTime) }).count) / Double(days)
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
                                     face: .drinks(counts[night.id] ?? 0), size: size, curve: curve(night)) { EmptyView() })
        case .stats:
            return AnyView(NightCard(date: date(night), name: night.displayName,
                                     face: .stats(statLines(night)), size: size, curve: curve(night)) { EmptyView() })
        case .photosFirst(let counts):
            guard night.id == first else {
                return AnyView(NightCard(date: date(night), name: night.displayName,
                                         face: .drinks(counts[night.id] ?? 0), size: size, curve: curve(night)) { EmptyView() })
            }
            return AnyView(NightCard(date: date(night), name: night.displayName,
                                     face: .photos(count: 5, showing: 1), size: size, curve: curve(night)) {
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
        stageColor: IntoxicationStage.stage(for: 0.064).colorOnDark, drinks: 3,
        elapsed: FriendNightFormat.duration(80 * 60)
    )

    private static let longLive = NightsActiveNight(
        name: "Cumpleaños de Fernanda en la terraza del Hotel Condesa", bac: 0.362,
        stageName: "Danger", stageColor: IntoxicationStage.stage(for: 0.362).colorOnDark,
        drinks: 104, elapsed: FriendNightFormat.duration((26 * 60 + 5) * 60)
    )

    private static func pages() -> [(name: String, view: AnyView)] {
        var pages: [(name: String, view: AnyView)] = []

        // A new account: nothing tracked, nothing running.
        pages.append(("no-nights", screen(greeting: "Hey", hero: ring(value: 0, of: [])) {
            EmptyView()
        }))

        pages.append(("photos-mode", screen(nights: nights, mode: .photos,
                                            hero: ring(value: 15, of: nights),
                                            faces: .drinks(drinks)) {
            EmptyView()
        }))

        pages.append(("stats-mode", screen(nights: nights, mode: .stats, coachHasNews: true,
                                           hero: ring(.twoWeeks, .peakBAC, value: averagePeak(nights), of: nights, days: 14),
                                           faces: .stats) {
            EmptyView()
        }))

        // The first card plays its photos; the others have none, and the second no alcohol either.
        pages.append(("photo-card", screen(nights: [nights[0], nights[3], nights[2]], mode: .photos,
                                           hero: ring(.month, .nights, value: 4, of: nights, days: 30),
                                           faces: .photosFirst(drinks)) {
            EmptyView()
        }))

        pages.append(("night-in-progress", screen(nights: nights, active: true,
                                                  hero: ring(value: 18, of: nights, count: 5),
                                                  faces: .drinks(drinks)) {
            NightsActiveNightCard(night: live)
        }))

        // The longest names and numbers: a running night of 26 hours, a three-digit count,
        // a custom range with five-digit calories, and an update to install.
        pages.append(("long-values", screen(nights: longNights, active: true, mode: .photos,
                                            coachHasNews: true, greeting: "Hey, Maximiliano Alejandro",
                                            hero: ring(.custom, .calories, value: 33_295, of: longNights,
                                                       days: 90, range: "9 Sep – 8 Dec"),
                                            faces: .drinks(longDrinks)) {
            NightsActiveNightCard(night: longLive)
            NightsUpdateBanner(version: "1.0.29", storeURL: AppStoreUpdate.productURL) {}
        }))

        pages.append(("long-values-stats", AnyView(VStack(spacing: 0) {
            screen(nights: longNights, mode: .stats, hero: ring(value: 233, of: longNights),
                   faces: .stats) {
                EmptyView()
            }
            NightsSyncBanner(onRetry: {})
        })))

        pages.append(("signed-out", screen(signedIn: false, greeting: "Hey",
                                           hero: ring(value: 0, of: [])) {
            EmptyView()
        }))

        return pages
    }

    // MARK: - Drawing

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
            .frame(width: ScreenshotRig.width, alignment: .topLeading)
            .background(DSColor.background)
        let height = ScreenshotRig.fittedHeight(of: content
            .environment(\.dynamicTypeSize, text)
            .preferredColorScheme(.dark))
        let placed = Placed()
        let stack = NavigationStack {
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
        .preferredColorScheme(.dark)
        // Longer than the ring's own animation, should it run after all.
        return try await ScreenshotRig.draw(stack, height: height + slack, in: scene, settle: .milliseconds(1_100)) {
            // The page's own word on where it is; the bare measure if it never said.
            let reported = placed.frame.height >= 1
            let top = reported ? placed.frame.minY : 0
            let drawn = reported ? min(placed.frame.height.rounded(.up), ScreenshotRig.maxHeight) : height
            print("NIGHTS-PLACED top \(top) height \(drawn) measured \(height) reported \(reported)")
            return (top: top, height: drawn)
        }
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
