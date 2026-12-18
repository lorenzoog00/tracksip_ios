//
//  ScreenshotRig.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws views into PNGs for a look without a device, the way every screenshot test does:
/// on the app's background, at an iPhone's width, in dark mode, each page at the default text
/// size and at a large accessibility one. The PNGs land in `build/screenshots/<folder>/`,
/// uploaded with the `screenshots` artifact; only a missing image fails.
///
///     try await ScreenshotRig.shoot([
///         ("typical", AnyView(NightsContent(...))),
///         ("empty", AnyView(NightsContent(...))),
///     ], into: "nights")
@MainActor
enum ScreenshotRig {
    static let width: CGFloat = 375
    /// Taller than any page; a page that reports more is drawn cut.
    static let maxHeight: CGFloat = 6000
    /// An iPhone's screen height, without its status bar and home indicator.
    static let phoneHeight: CGFloat = 760
    /// The tallest slice drawn at once: a window much taller than a screen draws nothing (at
    /// 3x it passes the layer size limit), so a tall page is drawn a slice at a time.
    static let sliceHeight: CGFloat = 1600

    static let sizes: [(name: String, text: DynamicTypeSize)] = [
        ("default", .large),
        ("ax3", .accessibility3),
    ]

    typealias Page = (name: String, view: AnyView)

    /// Every page at every size, as `<page>-<size>.png` in `folder` ("nights", "coach/after").
    /// - Parameter settle: How long a page runs before it is drawn, for its animations.
    static func shoot(_ pages: [Page], into folder: String, settle: Duration = .milliseconds(500)) async throws {
        try await shoot(pages, into: folder) { view, text, scene in
            try await render(view, text: text, in: scene, settle: settle)
        }
    }

    /// Every page at every size, drawn by a screen's own `render` (inside a navigation stack,
    /// say), as `<page>-<size>.png` in `folder`.
    static func shoot(_ pages: [Page], into folder: String,
                      render: (AnyView, DynamicTypeSize, UIWindowScene) async throws -> UIImage) async throws {
        let scene = try await windowScene()
        let directory = try outputDirectory(folder)
        for page in pages {
            for size in sizes {
                let image = try await render(page.view, size.text, scene)
                try save(image, as: "\(page.name)-\(size.name).png", in: directory)
            }
        }
    }

    /// The page at its own height, on the app's background, pinned to the top.
    static func render(_ page: AnyView, text: DynamicTypeSize, in scene: UIWindowScene,
                       settle: Duration = .milliseconds(500)) async throws -> UIImage {
        let content = page
            .frame(width: width, alignment: .topLeading)
            .background(DSColor.background)
            .environment(\.dynamicTypeSize, text)
            .preferredColorScheme(.dark)
        let height = fittedHeight(of: content)
        guard height > sliceHeight else {
            return try await draw(content.frame(maxHeight: .infinity, alignment: .top), height: height,
                                  in: scene, settle: settle)
        }
        var slices: [UIImage] = []
        var top: CGFloat = 0
        while top < height {
            let slice = min(sliceHeight, height - top)
            let part = content
                .frame(height: height, alignment: .top)
                .offset(y: -top)
                .frame(height: slice, alignment: .top)
                .clipped()
            slices.append(try await draw(part, height: slice, in: scene, settle: settle))
            top += slice
        }
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format(scale: slices[0].scale))
            .image { _ in
                var y: CGFloat = 0
                for slice in slices {
                    slice.draw(at: CGPoint(x: 0, y: y))
                    y += slice.size.height
                }
            }
    }

    /// How tall the content lays itself out at the rig's width, up to `maxHeight`.
    static func fittedHeight(of content: some View) -> CGFloat {
        let measuring = UIHostingController(rootView: content)
        measuring.safeAreaRegions = []
        let fitted = measuring.sizeThatFits(in: CGSize(width: width, height: 10_000)).height
        return fitted.isFinite && fitted >= 1 ? min(fitted.rounded(.up), maxHeight) : maxHeight
    }

    /// The view in a window of its own, `height` tall, above the app's. `crop`, asked once the
    /// view has settled, picks the part of the window the picture is: its top and its height.
    static func draw(_ root: some View, height: CGFloat, in scene: UIWindowScene,
                     settle: Duration = .milliseconds(500),
                     crop: (() -> (top: CGFloat, height: CGFloat))? = nil) async throws -> UIImage {
        let hosting = UIHostingController(rootView: root)
        hosting.safeAreaRegions = []
        hosting.view.backgroundColor = .black
        let windowBounds = CGRect(x: 0, y: 0, width: width, height: height)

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
        try await Task.sleep(for: settle)
        window.layoutIfNeeded()

        let picture = crop?() ?? (top: 0, height: height)
        let bounds = CGRect(x: 0, y: 0, width: width, height: picture.height)
        return UIGraphicsImageRenderer(bounds: bounds, format: format(scale: min(scene.screen.scale, 2))).image { _ in
            _ = window.drawHierarchy(in: windowBounds.offsetBy(dx: 0, dy: -picture.top), afterScreenUpdates: true)
        }
    }

    static func save(_ image: UIImage, as name: String, in directory: URL) throws {
        let png = try #require(image.pngData(), "\(name): no PNG")
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        print("SHOT \(directory.lastPathComponent)/\(name) \(Int(image.size.width))x\(Int(image.size.height))")
        #expect(!png.isEmpty)
    }

    /// The app's scene: the tests run hosted in the app.
    static func windowScene() async throws -> UIWindowScene {
        for _ in 0..<50 {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let active = scenes.first(where: { $0.activationState == .foregroundActive }) {
                return active
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return try #require(scene, "Tests must run hosted in the app")
    }

    /// `build/screenshots/<folder>/` in the simulator, a temporary folder on a device.
    static func outputDirectory(_ folder: String) throws -> URL {
        #if targetEnvironment(simulator)
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("build/screenshots/\(folder)", isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("shots/\(folder)", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func format(scale: CGFloat) -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.preferredRange = .standard
        return format
    }

    private final class FlatWindow: UIWindow {
        override var safeAreaInsets: UIEdgeInsets { .zero }
    }
}
