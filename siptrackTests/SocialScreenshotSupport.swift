//
//  SocialScreenshotSupport.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Hand-made friends, nights and photos for the Social pictures, and the drawing they share.
/// The photos are drawn here and kept in `photos` under the posts' URLs, which the pages'
/// `SocialServices` hands to the cards, so they draw them at once: nothing is downloaded. Not
/// `PostedPhotoCache`: it keeps 8, and the feed's pictures need 17.
@MainActor
enum SocialShots {
    static let now = Date()
    /// Every photo `post` drew, under its posted URL.
    static var photos: [URL: UIImage] = [:]
    /// The tallest window drawn at once: one much taller draws nothing (a 3600 pt feed came
    /// out transparent), so a taller page is drawn in pieces of this height.
    static let tileHeight: CGFloat = 1200
    static let width: CGFloat = 375
    static let maxHeight: CGFloat = 6000

    static let ana = FriendProfile(uid: "ana", username: "anapaula", photoURL: nil, avatarColor: "#7C5CFF")
    static let diego = FriendProfile(uid: "diego", username: "diego.r", photoURL: nil, avatarColor: "#30D158")
    static let sofia = FriendProfile(uid: "sofia", username: "sofia_m", photoURL: nil, avatarColor: "#FF6B6B")
    static let marco = FriendProfile(uid: "marco", username: "marco", photoURL: nil, avatarColor: "#F0A830")
    static let me = FriendProfile(uid: "me", username: "lorenzo", photoURL: nil, avatarColor: "#40AAFF")

    // MARK: - Nights and posts

    /// A night that rose to `peak` and falls slowly, sampled every 5 minutes.
    static func night(startedMinutesAgo: Double, endedMinutesAgo: Double? = nil, peak: Double) -> SharedNight {
        let start = now.addingTimeInterval(-startedMinutesAgo * 60)
        let end = endedMinutesAgo.map { now.addingTimeInterval(-$0 * 60) }
        let last = end ?? now.addingTimeInterval(-10 * 60)
        let count = Int(((end ?? now).timeIntervalSince(start) / SharedNight.sampleInterval).rounded(.up)) + 2
        let samples = (0..<count).map { i -> Double in
            let t = Double(i) / Double(max(count - 1, 1))
            return max(0, peak * (t < 0.4 ? t / 0.4 : 1 - (t - 0.4) * 0.6))
        }
        let drinks = ["Beer", "Margarita", "Beer"].enumerated().map { index, name in
            SharedDrink(name: name, icon: name == "Beer" ? "beer-outline" : "wine-outline",
                        at: start.addingTimeInterval(Double(index + 1) * 15 * 60))
        }
        return SharedNight(startedAt: start, endedAt: end, lastDrinkAt: last,
                           expiresAt: (end ?? now).addingTimeInterval(SharedNight.lifetime),
                           samples: samples, drinks: drinks)
    }

    static func feedItem(_ profile: FriendProfile, _ night: SharedNight) -> FeedItem {
        FeedItem(profile: profile, night: night)
    }

    /// The friends out tonight, for the bubbles: three live, two ended.
    static var liveRow: [FeedItem] {
        [
            feedItem(ana, night(startedMinutesAgo: 95, peak: 0.062)),
            feedItem(diego, night(startedMinutesAgo: 40, peak: 0.021)),
            feedItem(sofia, night(startedMinutesAgo: 200, peak: 0.105)),
            feedItem(marco, night(startedMinutesAgo: 400, endedMinutesAgo: 130, peak: 0.04)),
            feedItem(FriendProfile(uid: "lu", username: "lu", photoURL: nil, avatarColor: "#40AAFF"),
                     night(startedMinutesAgo: 600, endedMinutesAgo: 300, peak: 0.03)),
        ]
    }

    /// A posted photo of `profile`'s `night`, its photos drawn and waiting in the cache.
    static func post(_ id: String, by profile: FriendProfile, night: SharedNight, minutesAgo: Double,
                     drink: String, icon: String, number: Int, bac: Double?, inset: Bool = true,
                     colors: (UIColor, UIColor) = (.systemIndigo, .systemOrange), isMine: Bool = false) -> PhotoFeedItem {
        let main = URL(string: "https://shots.invalid/\(id)-main.jpg")!
        let small = inset ? URL(string: "https://shots.invalid/\(id)-inset.jpg")! : nil
        photos[main] = UIImage(data: jpeg(photo(colors.0, colors.1, label: drink)))
        if let small {
            photos[small] = UIImage(data: jpeg(photo(.systemTeal, .systemPink, label: "", side: 540)))
        }
        let post = PhotoPost(id: id, owner: profile.uid, startedAt: night.startedAtMs,
                             takenAt: now.addingTimeInterval(-minutesAgo * 60),
                             mainURL: main, insetURL: small,
                             drinkName: drink, drinkIcon: icon, drinkNumber: number, bac: bac)
        return PhotoFeedItem(profile: profile, night: night, post: post, isMine: isMine)
    }

    /// A post on its way, from `assetId` (a photo saved with `NightPhotoStore`).
    static func queued(_ state: QueuedPost.State, attempts: Int, assetId: String,
                       photoId: String = "AbCdEfGhIjKlMnOpQrSt") -> QueuedPost {
        QueuedPost(
            photoId: photoId, localAssetId: assetId, eventId: "shot-night",
            startedAt: 1_800_000_000_000, takenAt: now.addingTimeInterval(-60),
            drinkName: "Margarita", drinkIcon: "wine-outline", drinkNumber: 3, bac: 0.061,
            attempts: attempts, nextAttemptAt: now, state: state
        )
    }

    // MARK: - Photos

    /// A busy picture, so blur and crops show.
    static func photo(_ start: UIColor, _ end: UIColor, label: String, side: CGFloat = 1080) -> UIImage {
        let size = CGSize(width: side, height: side * 4 / 3)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [start.cgColor, end.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                         locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero,
                                                     end: CGPoint(x: size.width, y: size.height), options: [])
            }
            for i in 0..<12 {
                let x = CGFloat((i * 173) % Int(side))
                let y = CGFloat((i * 311) % Int(size.height))
                UIColor.white.withAlphaComponent(0.45).setFill()
                UIBezierPath(ovalIn: CGRect(x: x, y: y, width: side / 9, height: side / 9)).fill()
            }
            (label as NSString).draw(at: CGPoint(x: side * 0.08, y: size.height * 0.45), withAttributes: [
                .font: UIFont.systemFont(ofSize: side / 10, weight: .heavy),
                .foregroundColor: UIColor.white,
            ])
        }
    }

    static func jpeg(_ image: UIImage) -> Data {
        image.jpegData(compressionQuality: 0.8) ?? Data()
    }

    // MARK: - Drawing

    private final class FlatWindow: UIWindow {
        override var safeAreaInsets: UIEdgeInsets { .zero }
    }

    /// `page` 375 pt wide on the app's background: at its own height, or at `height` for a
    /// screen that fills whatever it is given (a scroll view, a sheet).
    static func render<Page: View>(_ page: Page, text: DynamicTypeSize, height fixed: CGFloat? = nil,
                                   in scene: UIWindowScene,
                                   settle: Duration = .milliseconds(1200)) async throws -> UIImage {
        let content = page
            .frame(width: width, alignment: .topLeading)
            .background(DSColor.background)
            .environment(\.dynamicTypeSize, text)
            .preferredColorScheme(.dark)
        var height = fixed ?? maxHeight
        if fixed == nil {
            let measuring = UIHostingController(rootView: content)
            measuring.safeAreaRegions = []
            let fitted = measuring.sizeThatFits(in: CGSize(width: width, height: 10_000)).height
            height = fitted.isFinite && fitted >= 1 ? min(fitted.rounded(.up), maxHeight) : maxHeight
        }
        let whole = content.frame(height: height, alignment: .top)
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(scene.screen.scale, 2)
        format.preferredRange = .standard
        guard height > tileHeight else {
            return try await draw(whole, height: height, in: scene, settle: settle, format: format)
        }
        // Piece by piece, each the page moved up under a window of `tileHeight`, then stacked.
        var tiles: [(top: CGFloat, image: UIImage)] = []
        for top in stride(from: CGFloat.zero, to: height, by: tileHeight) {
            let tile = min(tileHeight, height - top)
            let piece = whole
                .offset(y: -top)
                .frame(width: width, height: tile, alignment: .top)
                .clipped()
            tiles.append((top, try await draw(piece, height: tile, in: scene, settle: settle, format: format)))
        }
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            for tile in tiles {
                tile.image.draw(at: CGPoint(x: 0, y: tile.top))
            }
        }
    }

    /// `page` drawn in a window of its own, `height` tall.
    private static func draw<Page: View>(_ page: Page, height: CGFloat, in scene: UIWindowScene,
                                         settle: Duration, format: UIGraphicsImageRendererFormat) async throws -> UIImage {
        let hosting = UIHostingController(rootView: page)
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
        try await Task.sleep(for: settle)
        window.layoutIfNeeded()
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
    }

    static func save(_ image: UIImage, as name: String, in folder: String) throws {
        let directory = try outputDirectory(folder)
        let png = try #require(image.pngData(), "\(name): no PNG")
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        print("SOCIAL-SHOT \(folder)/\(name) \(Int(image.size.width))x\(Int(image.size.height))")
        #expect(!png.isEmpty)
    }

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

    /// `build/screenshots/social/<folder>/`, which CI uploads with the `screenshots` artifact.
    private static func outputDirectory(_ folder: String) throws -> URL {
        #if targetEnvironment(simulator)
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("build/screenshots/social", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("social-shots/\(folder)", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// "default" or "ax3".
    static func sizeName(_ text: DynamicTypeSize) -> String {
        text == .large ? "default" : "ax3"
    }
}
