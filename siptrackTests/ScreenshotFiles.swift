import Foundation
import SwiftUI
import Testing
import UIKit

/// What the screenshot tests share: the app's window to draw in, and where the PNGs go.
/// On the simulator that is `build/screenshots/<folder>/`, uploaded with the `screenshots`
/// artifact; only a missing image fails a test, how it looks is for a person.
@MainActor
enum ScreenshotFiles {
    /// The app's scene, once it is up. The tests run hosted in the app.
    static func windowScene() async -> UIWindowScene? {
        for _ in 0..<50 {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let active = scenes.first(where: { $0.activationState == .foregroundActive }) {
                return active
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    /// Draws the view in a dark window of this size over the app, after it has settled.
    static func render<Content: View>(_ content: Content, size: CGSize,
                                      in scene: UIWindowScene) async throws -> UIImage {
        let bounds = CGRect(origin: .zero, size: size)
        let window = UIWindow(windowScene: scene)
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
        try await Task.sleep(for: .milliseconds(1200))
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = scene.screen.scale
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
    }

    static func directory(_ folder: String) throws -> URL {
        #if targetEnvironment(simulator)
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("build", isDirectory: true)
            .appendingPathComponent("screenshots", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(folder)-shots", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Writes the PNG and logs "<TAG>-SHOT <name>".
    static func save(_ image: UIImage, as name: String, in directory: URL, tag: String) throws {
        let png = try #require(image.pngData(), "\(name): no PNG")
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        print("\(tag)-SHOT \(name)")
        #expect(!png.isEmpty)
    }
}
