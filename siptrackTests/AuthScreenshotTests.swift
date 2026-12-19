//
//  AuthScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws the email forms: create account (with and without Apple and Google), sign in,
/// forgot password and the two ways into "Check your email", each at the default text size
/// and at a large accessibility one, for a look without a device. A page is drawn one phone
/// tall at the default size and two tall at the large one, so nothing hides under the fold.
/// Nothing here signs in or waits on the network: the stores are the app's own, signed out,
/// and the verification page is drawn with its checks for the link turned off.
/// The PNGs land in `build/screenshots/auth/<phase>/`, uploaded with the `screenshots`
/// artifact. Only a missing image fails; how they look is for a person, against the mockup.
@Suite(.serialized)
@MainActor
struct AuthScreenshotTests {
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

    @Test func rendersEveryEmailSignInScreen() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let pages = Self.pages()
        #expect(pages.count == 6)
        for page in pages {
            for size in Self.sizes {
                let height: CGFloat? = page.height == .screen ? Self.phoneHeight * size.screens : nil
                let image = try await Self.render(page.view, text: size.text, height: height, in: scene)
                try Self.save(image, as: "\(page.name)-\(size.name).png", in: directory)
            }
        }
    }

    // MARK: - Pages

    /// Never sent anywhere: the verification page only shows the address.
    private static let address = "someone@example.com"
    private static let password = "not-a-real-password"

    /// The objects the screens read from the environment: the app's own, signed out.
    private static func hosted(_ view: some View) -> AnyView {
        let container = AppContainer.shared
        return AnyView(view
            .environmentObject(container.appState)
            .environmentObject(container.friends)
            .environmentObject(FirebaseManager.shared)
            .environment(container.router)
            .environment(container.session)
            .environment(container.profile))
    }

    /// "Check your email", without the checks it makes on its own while it is open.
    private static func verification(justSent: Bool) -> AnyView {
        hosted(NavigationStack {
            EmailVerificationView(email: address, password: password, justSent: justSent,
                                  onVerified: {}, onChangeEmail: {}, checksForTheLink: false)
        })
    }

    private static func pages() -> [(name: String, height: Height, view: AnyView)] {
        [
            ("create-account", .screen,
             hosted(NavigationStack { AuthView(startOnSignUp: true) })),
            ("sign-in", .screen,
             hosted(NavigationStack { AuthView(startOnSignUp: false) })),
            ("create-account-email-only", .screen,
             hosted(NavigationStack { AuthView(startOnSignUp: true, showsProviders: false) })),
            ("forgot-password", .screen,
             hosted(NavigationStack { ForgotPasswordView() })),
            ("verify-email-just-sent", .screen, verification(justSent: true)),
            ("verify-email-older-account", .screen, verification(justSent: false)),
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
        // Lets the navigation bar and the form settle before the picture is taken.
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
        print("AUTH-SHOT \(phase)/\(name) \(Int(image.size.width))x\(Int(image.size.height))")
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
            .appendingPathComponent("auth", isDirectory: true)
            .appendingPathComponent(phase, isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("auth-shots", isDirectory: true)
            .appendingPathComponent(phase, isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
