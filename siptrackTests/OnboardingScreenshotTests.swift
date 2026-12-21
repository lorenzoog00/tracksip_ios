//
//  OnboardingScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws the welcome, every step of the guided sign-up, Getting Started and the country
/// sheet, each at the default text size and at a large accessibility one, for a look without
/// a device. A full screen is drawn one phone tall at the default size and two tall at the
/// large one, so nothing hides under the fold; a sheet or a card at its own height. Nothing
/// here signs in or waits on the network: the stores are the app's own, signed out.
/// The PNGs land in `build/screenshots/onboarding/<phase>/`, uploaded with the `screenshots`
/// artifact. Only a missing image fails; how they look is for a person, against the mockup.
@Suite(.serialized)
@MainActor
struct OnboardingScreenshotTests {
    /// "before" for today's screens, "after" for the rebuilt ones.
    private static let phase = "after"

    private static let width: CGFloat = 375
    private static let phoneHeight: CGFloat = 812
    /// Taller than any page; a page that reports more is drawn cut.
    private static let maxHeight: CGFloat = 6000

    private static let sizes: [(name: String, text: DynamicTypeSize, screens: CGFloat)] = [
        ("default", .large, 1),
        ("ax3", .accessibility3, 2),
    ]

    private enum Height { case screen, fit }

    @Test func rendersEveryStepOfTheFirstTimeFlow() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let pages = Self.pages()
        #expect(pages.count == 10)
        for page in pages {
            for size in Self.sizes {
                let height: CGFloat? = page.height == .screen ? Self.phoneHeight * size.screens : nil
                let image = try await Self.render(page.view, text: size.text, height: height, in: scene)
                try Self.save(image, as: "\(page.name)-\(size.name).png", in: directory)
            }
        }
    }

    // MARK: - Pages

    private static let mexico = LegalBACLimits.find("MX") ?? LegalBACLimits.all[0]
    private static let spain = LegalBACLimits.find("ES") ?? LegalBACLimits.all[1]

    /// The objects the screens read from the environment: the app's own, signed out.
    private static func hosted(_ view: some View) -> AnyView {
        let container = AppContainer.shared
        return AnyView(view
            .environmentObject(container.appState)
            .environmentObject(container.friends)
            .environmentObject(FirebaseManager.shared)
            .environment(container.router)
            .environment(container.appState.nightStore)
            .environment(container.session)
            .environment(container.profile))
    }

    private static func country(_ result: CountryDetectionResult, current: LegalBACLimit?) -> AnyView {
        AnyView(CountryDetectedSheet(result: result, currentCountry: current, driverType: .general,
                                     onApply: { _ in }, onKeepMine: {}, onDontAskAgain: {}))
    }

    private static func pages() -> [(name: String, height: Height, view: AnyView)] {
        let plan: [SignUpStep] = [.username, .body, .disclaimer, .phone]
        return [
            ("welcome", .screen, hosted(WelcomeView())),
            ("step-1-username", .screen, hosted(OnboardingView(plan: plan, index: 0))),
            ("step-2-about-you", .screen, hosted(OnboardingView(plan: plan, index: 1))),
            ("step-3-disclaimer", .screen, hosted(OnboardingView(plan: plan, index: 2))),
            ("step-4-phone", .screen, hosted(OnboardingView(plan: plan, index: 3))),
            ("getting-started", .screen,
             hosted(NavigationStack { GettingStartedView(userID: "uid-onboarding-shots") })),
            ("getting-started-card", .screen,
             hosted(NavigationStack { GettingStartedCard(userID: "uid-onboarding-shots").padding() })),
            ("country-detected", .fit, country(.matched(mexico), current: nil)),
            ("country-detected-keep", .fit, country(.matched(mexico), current: spain)),
            ("country-unknown", .fit, country(.unknownCountry(code: "AQ", name: "Antarctica"), current: nil)),
        ]
    }

    // MARK: - Drawing

    private final class FlatWindow: UIWindow {
        override var safeAreaInsets: UIEdgeInsets { .zero }
    }

    /// The page at `height`, or at its own height when nil, on the app's background.
    private static func render(_ page: AnyView, text: DynamicTypeSize, height fixed: CGFloat?,
                               in scene: UIWindowScene) async throws -> UIImage {
        let content = page
            .frame(width: width, alignment: .topLeading)
            .background(DSColor.background)
            .environment(\.dynamicTypeSize, text)
            .preferredColorScheme(.dark)
        let height: CGFloat
        if let fixed {
            height = fixed
        } else {
            let measuring = UIHostingController(rootView: content)
            measuring.safeAreaRegions = []
            let fitted = measuring.sizeThatFits(in: CGSize(width: width, height: 10_000)).height
            height = fitted.isFinite && fitted >= 1 ? min(fitted.rounded(.up), maxHeight) : maxHeight
        }
        // Pinned to the top, so a page taller than the picture loses its end, not its title.
        let hosting = UIHostingController(rootView: content.frame(height: height, alignment: .top))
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
        // The welcome's lines fade in over its first second.
        try await Task.sleep(for: .milliseconds(1200))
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
        print("ONBOARDING-SHOT \(phase)/\(name) \(Int(image.size.width))x\(Int(image.size.height))")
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
            .appendingPathComponent("onboarding", isDirectory: true)
            .appendingPathComponent(phase, isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("onboarding-shots", isDirectory: true)
            .appendingPathComponent(phase, isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
