//
//  SettingsScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws every Settings page at the default text size and at a large accessibility one, for
/// a look without a device. The pages run on a fresh `AppLifecycle` and the real Firebase
/// manager, signed out as CI is; the signed-in Account and the permissions are drawn from
/// their content views. The PNGs land in `build/screenshots/settings/after/`, uploaded with
/// the `screenshots` artifact; the first run of phase 3's second pull request drew the old
/// pages to `settings/before/` with this same code. Only a missing image fails.
@Suite(.serialized)
@MainActor
struct SettingsScreenshotTests {
    private static let width: CGFloat = 375
    /// An iPhone's height: the least a picture is.
    private static let minHeight: CGFloat = 667
    /// The tallest picture. Lock Screen drinks lists every drink and is drawn cut here: a
    /// window near 4,000 points drew nothing at all (all of `settings/before` and the first
    /// `settings/after` came out empty for that page), and 1,667 points drew fine.
    private static let maxHeight: CGFloat = 2000

    private static let sizes: [(name: String, text: DynamicTypeSize, category: UIContentSizeCategory)] = [
        ("default", .large, .large),
        ("ax3", .accessibility3, .accessibilityExtraLarge),
    ]

    @Test func rendersEverySettingsPage() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let state = TestApp().state
        let friends = FriendsStore(links: state.friendsLinks, service: FakeFriendsService(), social: FakeSocialService())
        let router = Router()
        let detector = LocationCountryDetector()
        let pages = Self.pages()
        #expect(pages.count == 16)
        for page in pages {
            for size in Self.sizes {
                let content = page.view
                    .environment(\.dynamicTypeSize, size.text)
                    .appStores(state)
                    .environmentObject(friends)
                    .environmentObject(FirebaseManager.shared)
                    .environmentObject(detector)
                    .environment(router)
                    .environment(state.session)
                    .environment(state.profileStore)
                    .environment(state.drinkCatalog)
                    .environment(state.nightStore)
                    .environment(SettingsEnvironment.inert)
                    .preferredColorScheme(.dark)
                let image = try await Self.render(AnyView(content), category: size.category, in: scene)
                try Self.save(image, as: "\(page.name)-\(size.name).png", in: directory)
            }
        }
    }

    // MARK: - Pages

    private static let me = FriendsSamples.profile("lalo", name: "Lalo", color: "#C7B8FF")

    /// The pages as CI has them, signed out, under the names of the pages they replace;
    /// then the signed-in Account and the permissions in each state, which only the new
    /// pages can be drawn in without an account.
    private static func pages() -> [(name: String, view: AnyView)] {
        [
            ("root", AnyView(NavigationStack { SettingsView() })),
            ("account", pushed(AccountScreen())),
            ("body", pushed(BodyScreen())),
            ("drink-drive-limit", pushed(DrinkDriveLimitScreen())),
            ("coach", pushed(CoachScreen())),
            ("notifications", pushed(NotificationsScreen())),
            ("notifications-guide-water", pushed(NotificationsScreen(guideTarget: .water))),
            ("who-sees-what", pushed(WhoSeesWhatScreen())),
            ("lock-screen-drinks", pushed(LockScreenDrinksScreen())),
            ("help", pushed(HelpScreen())),
            ("photo-storage", pushed(PhotoStorageScreen(survey: NightPhotoSurveyTests.sampleSurvey,
                                                        search: NightPhotoSurveyTests.sampleSearch))),
            ("root-header-signed-in", pushed(SettingsScrollPage("Settings", largeTitle: true) {
                SettingsSection {
                    SettingsHeaderCard(profile: me, pill: SettingsCopy.headerPill(isSignedIn: true, hasPhone: false))
                }
                SettingsSection {
                    SettingsHeaderCard(profile: FriendsSamples.profile("regina", color: "#FFB3C7"), pill: nil)
                }
            })),
            ("account-signed-in", pushed(AccountContent(isSignedIn: true, profile: me,
                                                        phoneNumber: "+525512345678", email: "lalo@example.com"))),
            ("account-signed-in-no-phone", pushed(AccountContent(isSignedIn: true, profile: me,
                                                                 phoneNumber: nil, email: nil))),
            ("permissions", pushed(PermissionsContent(statuses: [
                .camera: .allowed, .photos: .notAsked, .contacts: .limited, .notifications: .denied,
                .location: .allowed,
            ], onTap: { _ in }, onOpenSettings: {}))),
            ("permissions-loading", pushed(PermissionsContent(statuses: [:], onTap: { _ in },
                                                              onOpenSettings: {}))),
        ]
    }

    /// A page pushed on a stack, under its bar with the back button, as a phone shows it.
    private static func pushed<Page: View>(_ page: Page) -> AnyView {
        AnyView(NavigationStack(path: .constant([0])) {
            Color.clear
                .navigationTitle("Settings")
                .navigationDestination(for: Int.self) { _ in page }
        })
    }

    // MARK: - Drawing

    private final class FlatWindow: UIWindow {
        override var safeAreaInsets: UIEdgeInsets { .zero }
    }

    /// The page at the height of what it scrolls, found in the window, on the app's
    /// background. A page with nothing to scroll is drawn at an iPhone's height.
    private static func render(_ page: AnyView, category: UIContentSizeCategory,
                               in scene: UIWindowScene) async throws -> UIImage {
        let hosting = UIHostingController(rootView: page.background(DSColor.background))
        hosting.safeAreaRegions = []
        hosting.view.backgroundColor = .black
        hosting.traitOverrides.preferredContentSizeCategory = category

        let window = FlatWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: maxHeight)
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
        try await Task.sleep(for: .milliseconds(700))
        window.layoutIfNeeded()

        let measured = scrolledHeight(in: window) ?? minHeight
        let height = min(max(measured.rounded(.up), minHeight), maxHeight)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        window.frame = bounds
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        window.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = min(scene.screen.scale, 2)
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
    }

    /// How far down the page's scrolling content ends: the first full-width scroll view's
    /// top in the window, its insets and its content.
    private static func scrolledHeight(in window: UIWindow) -> CGFloat? {
        var queue: [UIView] = [window]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let scroll = view as? UIScrollView, scroll.contentSize.height > 0,
               scroll.bounds.width >= width - 1 {
                let top = scroll.superview?.convert(scroll.frame.origin, to: window).y ?? 0
                let insets = scroll.adjustedContentInset
                return top + insets.top + scroll.contentSize.height + insets.bottom
            }
            queue.append(contentsOf: view.subviews)
        }
        return nil
    }

    private static func save(_ image: UIImage, as name: String, in directory: URL) throws {
        let png = try #require(image.pngData(), "\(name): no PNG")
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        print("SETTINGS-SHOT \(name) \(Int(image.size.width))x\(Int(image.size.height))")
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
            .appendingPathComponent("settings", isDirectory: true)
            .appendingPathComponent("after", isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("settings-shots", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
