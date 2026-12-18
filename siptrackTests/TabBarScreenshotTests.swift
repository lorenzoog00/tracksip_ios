//
//  TabBarScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws the bottom tab bar and the live night pill as the owner sees them, for a look
/// without a device: the bar over Social and over Nights, with a night running (the white
/// camera) and with none (the gold Start a night disc), at the default and a large
/// accessibility text size; and the pill with a night running, and with none, where nothing
/// draws. The PNGs land in `build/screenshots/tabbar/`, which CI uploads with the
/// `screenshots` artifact. Only a missing image fails; how they look is for a person.
@Suite(.serialized)
@MainActor
struct TabBarScreenshotTests {
    private struct Phone {
        let name: String
        let size: CGSize
        let safeArea: UIEdgeInsets
    }

    private final class PhoneWindow: UIWindow {
        var phoneSafeArea = UIEdgeInsets.zero
        override var safeAreaInsets: UIEdgeInsets { phoneSafeArea }
    }

    /// Where a view was drawn.
    private final class FrameProbe {
        var frame = CGRect.null
    }

    /// A long page that scrolls itself to its end.
    private struct LongPage: View {
        let end: FrameProbe
        @State private var position = ScrollPosition(edge: .top)

        var body: some View {
            ScrollView {
                VStack(spacing: 0) {
                    Color.black.frame(height: 2000)
                    Color.red.frame(height: 40)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { end.frame = $0 }
                }
            }
            .scrollPosition($position)
            .task {
                // Again as the safe area settles.
                for _ in 0..<8 {
                    position.scrollTo(edge: .bottom)
                    try? await Task.sleep(for: .milliseconds(80))
                }
            }
        }
    }

    /// A page in a navigation stack over a bar, the way `AppTabBarHost` puts them.
    private struct PageOverBar<Page: View>: View {
        let bar: FrameProbe
        let page: Page
        @State private var barTop: CGFloat?

        var body: some View {
            NavigationStack { page }
                .environment(\.appTabBarTop, barTop)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.clear
                        .frame(height: 96)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            bar.frame = $0
                            barTop = $0.minY
                        }
                }
        }
    }

    private static let sizes: [(name: String, text: DynamicTypeSize)] = [
        ("default", .large),
        ("ax3", .accessibility3),
    ]

    private static let me = FriendProfile(uid: "me", username: "you", photoURL: nil, avatarColor: "#F0A830")

    /// The bar along the bottom of this simulator's screen, its home indicator under it.
    @Test func rendersTheBar() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let phone = Self.bottomStrip(in: scene)
        let margin = AppTabBarLayout.bottomMargin(overHomeIndicator: phone.safeArea.bottom > 0)

        let tabs: [(name: String, tab: AppTab)] = [("social", .social), ("nights", .home)]
        let nights: [(name: String, running: Bool)] = [("night", true), ("no-night", false)]
        for tab in tabs {
            for night in nights {
                for size in Self.sizes {
                    let bar = Self.bar(selected: tab.tab, nightRunning: night.running)
                    let image = try await Self.render(Self.overBackdrop(bar, margin: margin, text: size.text),
                                                      phone: phone, in: scene)
                    try Self.save(image, as: "bar-\(tab.name)-\(night.name)-\(size.name).png", in: directory)
                }
            }
        }

        // The post-drink ring round the camera, and Social's activity count.
        let nudged = Self.bar(selected: .home, nightRunning: true, nudgesPhoto: true)
        let nudgedImage = try await Self.render(Self.overBackdrop(nudged, margin: margin, text: .large),
                                                phone: phone, in: scene)
        try Self.save(nudgedImage, as: "bar-nights-night-nudge-default.png", in: directory)

        // The camera in the night's stage colour: yellow, red-orange, and Danger's dark red
        // with a white camera.
        for (name, bac) in [("buzzed", 0.04), ("impaired", 0.11), ("danger", 0.36)] {
            let staged = Self.bar(selected: .home, nightRunning: true, liveBAC: bac)
            let stagedImage = try await Self.render(Self.overBackdrop(staged, margin: margin, text: .large),
                                                    phone: phone, in: scene)
            try Self.save(stagedImage, as: "bar-nights-camera-\(name)-default.png", in: directory)
        }
        let requests = Self.bar(selected: .social, nightRunning: false, unseenActivity: 3)
        let requestsImage = try await Self.render(Self.overBackdrop(requests, margin: margin, text: .large),
                                                  phone: phone, in: scene)
        try Self.save(requestsImage, as: "bar-social-requests-default.png", in: directory)
    }

    /// The lens is on screen where the finger is, all along the bar: in 1.0.22 it stayed on
    /// Social wherever the finger went. Also draws it over Search, in its real glass.
    @Test func theLensFollowsTheFinger() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let screen = scene.screen.bounds.size
        let phone = Phone(name: "lens", size: CGSize(width: screen.width, height: 240), safeArea: .zero)
        let inset = AppTabBarLayout.sideInset
        let barWidth = screen.width - 2 * inset

        for share in [0.1, 0.5, 0.9] {
            let fingerX = barWidth * share
            let probe = FrameProbe()
            let view = ZStack(alignment: .topLeading) {
                Color.black
                Color.clear
                    .frame(width: barWidth, height: AppTabBarLayout.height)
                    .overlay(alignment: .leading) {
                        AppTabBarLensPlace(isUp: true, fingerX: fingerX, barWidth: barWidth) {
                            Color.red.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                probe.frame = $0
                            }
                        }
                    }
                    .padding(.leading, inset)
            }
            _ = try await Self.render(view, phone: phone, in: scene)
            let expected = inset + AppTabBarLayout.lensX(at: fingerX, barWidth: barWidth)
            #expect(abs(probe.frame.minX - expected) < 1, "The lens is at \(probe.frame) for a finger at \(fingerX)")
        }

        let strip = Self.bottomStrip(in: scene)
        let margin = AppTabBarLayout.bottomMargin(overHomeIndicator: strip.safeArea.bottom > 0)
        let bar = Self.bar(selected: .home, nightRunning: false)
            .overlay(alignment: .leading) {
                AppTabBarLensPlace(isUp: true, fingerX: barWidth * 0.7, barWidth: barWidth) {
                    Color.clear.modifier(AppTabBarLens())
                }
                .padding(.leading, inset)
            }
        let image = try await Self.render(Self.overBackdrop(bar, margin: margin, text: .large), phone: strip, in: scene)
        try Self.save(image, as: "bar-lens-search.png", in: directory)
    }

    /// Scrolled to its end, a page inside a navigation stack ends where the bar starts: the
    /// shortcuts at the end of Nights used to stay under it.
    @Test func aPageEndsAboveTheBar() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let screen = scene.screen.bounds.size
        let safeArea = Self.appWindow(in: scene)?.safeAreaInsets ?? .zero
        let phone = Phone(name: "page", size: screen, safeArea: safeArea)
        let bar = FrameProbe()
        let end = FrameProbe()
        let page = LongPage(end: end).endsAboveAppTabBar()
        _ = try await Self.render(PageOverBar(bar: bar, page: page), phone: phone, in: scene)
        #expect(abs(end.frame.maxY - bar.frame.minY) < 1,
                "The page ends at \(end.frame.maxY), the bar starts at \(bar.frame.minY)")
    }

    /// The night screen's bar for the drink under way, from just logged to its time up.
    @Test func rendersTheDrinkBar() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let phone = Phone(name: "drink-bar", size: CGSize(width: scene.screen.bounds.width, height: 520),
                          safeArea: .zero)
        for size in Self.sizes {
            let bars = VStack(spacing: 24) {
                ForEach([0.0, 10, 17, 30], id: \.self) { minutes in
                    DrinkTimeBar(title: "Your beer",
                                 time: DrinkTime(startedAt: Date().addingTimeInterval(-minutes * 60), minutes: 20),
                                 isOnScreen: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppColors.background)
            .dynamicTypeSize(size.text)
            let image = try await Self.render(bars, phone: phone, in: scene)
            try Self.save(image, as: "drink-bar-\(size.name).png", in: directory)
        }
    }

    /// The pill at the top of Social with a night running, a driving night too, and with no
    /// night, where nothing draws.
    @Test func rendersTheLiveNightPill() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let phone = Self.topStrip(in: scene)
        let state = Self.appState(night: Self.night(driving: false))

        for size in Self.sizes {
            let pill = LiveNightPill(night: Self.night(driving: false), bac: 0.062)
                .modifier(LiveNightPillPlacement())
            let image = try await Self.render(Self.underStatusBar(pill, state: state, text: size.text),
                                              phone: phone, in: scene)
            try Self.save(image, as: "pill-night-\(size.name).png", in: directory)
        }

        let driving = LiveNightPill(night: Self.night(driving: true), bac: 0.031)
            .modifier(LiveNightPillPlacement())
        let drivingImage = try await Self.render(Self.underStatusBar(driving, state: state, text: .large),
                                                 phone: phone, in: scene)
        try Self.save(drivingImage, as: "pill-driving-default.png", in: directory)

        // The real slot with no night running: nothing.
        let empty = Self.appState(night: nil)
        let none = ZStack(alignment: .top) {
            AppColors.background.ignoresSafeArea()
        }
        .liveNightPill()
        let noneImage = try await Self.render(Self.underStatusBar(none, state: empty, text: .large),
                                              phone: phone, in: scene)
        try Self.save(noneImage, as: "pill-none-default.png", in: directory)
    }

    // MARK: - Scene

    private static let now = Date()

    private static func bar(selected: AppTab, nightRunning: Bool, liveBAC: Double? = nil,
                            nudgesPhoto: Bool = false, unseenActivity: Int = 0) -> AppTabBar {
        AppTabBar(
            selected: selected,
            nightRunning: nightRunning,
            liveStage: liveBAC.map { IntoxicationStage.stage(for: $0) },
            profile: me,
            unseenActivity: unseenActivity,
            friendsOut: true,
            nudgesPhoto: nudgesPhoto,
            centerHint: "",
            onTap: { _ in },
            onCenter: {}
        )
    }

    /// The dark app background with a photo in it, so the glass shows over a picture as well
    /// as over the dark.
    private static func overBackdrop(_ bar: some View, margin: CGFloat, text: DynamicTypeSize) -> some View {
        ZStack(alignment: .bottom) {
            ZStack(alignment: .top) {
                AppColors.background
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Color(red: 0.36, green: 0.30, blue: 0.78), Color(red: 0.96, green: 0.55, blue: 0.20)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .frame(height: 150)
                    .padding(.horizontal, 16)
                    .padding(.top, 24)
            }
            .ignoresSafeArea()
            bar
                .padding(.bottom, margin)
        }
        .environment(\.dynamicTypeSize, text)
        .preferredColorScheme(.dark)
    }

    private static func underStatusBar(_ content: some View, state: AppState,
                                       text: DynamicTypeSize) -> some View {
        ZStack(alignment: .top) {
            AppColors.background.ignoresSafeArea()
            content
        }
        .environment(\.dynamicTypeSize, text)
        .environmentObject(state)
        .environment(routerOnSocial())
        .preferredColorScheme(.dark)
    }

    /// The pill is Social's: the Router the app would have there.
    private static func routerOnSocial() -> Router {
        let router = Router()
        router.selectedTab = .social
        return router
    }

    private static func night(driving: Bool) -> NightEvent {
        let start = now.addingTimeInterval(-89 * 60 - 20)
        return NightEvent(
            id: "tabbar-night", userId: nil, name: nil, startTime: start, endTime: nil,
            drivingMode: driving, bacLimit: nil, notes: nil, aiReport: nil, createdAt: start
        )
    }

    private static func appState(night: NightEvent?) -> AppState {
        let state = AppState()
        state.entries = []
        state.waterEntries = []
        state.foodEntries = []
        state.events = night.map { [$0] } ?? []
        state.bacTick = now
        return state
    }

    /// The bottom 240 pt of this simulator's screen, with its bottom safe area.
    private static func bottomStrip(in scene: UIWindowScene) -> Phone {
        let screen = scene.screen.bounds.size
        let bottom = appWindow(in: scene)?.safeAreaInsets.bottom ?? 0
        return Phone(name: "\(Int(screen.width))", size: CGSize(width: screen.width, height: 240),
                     safeArea: UIEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0))
    }

    /// The top 160 pt of this simulator's screen, with its status bar's safe area.
    private static func topStrip(in scene: UIWindowScene) -> Phone {
        let screen = scene.screen.bounds.size
        let top = appWindow(in: scene)?.safeAreaInsets.top ?? 20
        return Phone(name: "\(Int(screen.width))", size: CGSize(width: screen.width, height: 160),
                     safeArea: UIEdgeInsets(top: top, left: 0, bottom: 0, right: 0))
    }

    private static func appWindow(in scene: UIWindowScene) -> UIWindow? {
        scene.windows.first { $0.isKeyWindow } ?? scene.windows.first
    }

    // MARK: - Drawing

    private static func render<Content: View>(_ content: Content, phone: Phone,
                                              in scene: UIWindowScene) async throws -> UIImage {
        let bounds = CGRect(origin: .zero, size: phone.size)
        let window = PhoneWindow(windowScene: scene)
        window.phoneSafeArea = phone.safeArea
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
        // Layout, and the glass settling.
        try await Task.sleep(for: .milliseconds(900))
        window.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = scene.screen.scale
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        return renderer.image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
    }

    private static func save(_ image: UIImage, as name: String, in directory: URL) throws {
        let png = try #require(image.pngData(), "\(name): no PNG")
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        print("TABBAR-SHOT \(name)")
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
            .appendingPathComponent("tabbar", isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tabbar-shots", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
