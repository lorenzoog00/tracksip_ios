import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// The night camera: what the Simulator can show of the old camera view (no camera here)
/// and its one-time notice, into `build/screenshots/camera/before/`; the preview after the
/// shutter in each of its states and the cover of a night that is gone, into
/// `build/screenshots/camera/after/`.
@Suite(.serialized)
@MainActor
struct NightCameraScreenshotTests {
    @Test func rendersTheOldCamera() async throws {
        defer { NightScreenFixture.removeSaved() }
        let seen = Self.state(noticeSeen: true)
        let owed = Self.state(noticeSeen: false)
        let event = try #require(seen.events.first)
        try await Self.shoot([
            ("no-camera", AnyView(NightCameraView(event: event, onClose: {}).environmentObject(seen))),
            ("notice", AnyView(NightCameraView(event: event, onClose: {}).environmentObject(owed))),
        ], into: "camera/before")
    }

    @Test func rendersThePreview() async throws {
        let shot = TakenShot(main: Self.photo(.systemIndigo, .systemOrange), inset: Self.photo(.systemTeal, .systemPink),
                             stamp: PhotoStamp(drinkName: "Margarita", drinkIcon: "wine-outline", drinkNumber: 3,
                                               bac: 0.061))
        let phases: [(String, PostProgress.Phase, Bool)] = [
            ("preview-ready", .ready, false), ("preview-posting", .posting, false),
            ("preview-posted", .posted, false), ("preview-slow", .slow, false),
            ("preview-rejected", .rejected("That photo can't be posted."), false), ("preview-save", .ready, true),
        ]
        var pages: [ScreenshotRig.Page] = phases.map { name, phase, keeps in
            (name, AnyView(PostPreviewContent(model: .init(shot: shot, phase: phase, keepsOnPhone: keeps,
                                                           privateLine: keeps ? PhotoPosting.incognitoLine : nil))))
        }
        pages.append(("night-gone", AnyView(NightGoneCover())))
        try await Self.shoot(pages, into: "camera/after")
    }

    /// Each page as the whole screen of a phone.
    private static func shoot(_ pages: [ScreenshotRig.Page], into folder: String) async throws {
        try await ScreenshotRig.shoot(pages, into: folder) { view, text, scene in
            try await ScreenshotRig.draw(
                view.frame(width: ScreenshotRig.width, height: ScreenshotRig.phoneHeight)
                    .environment(\.dynamicTypeSize, text)
                    .preferredColorScheme(.dark),
                height: ScreenshotRig.phoneHeight, in: scene, settle: .seconds(1))
        }
    }

    private static func state(noticeSeen: Bool) -> AppState {
        let state = NightScreenFixture.appState(driving: false)
        state.userProfile.photoPostsNoticeSeen = noticeSeen
        return state
    }

    /// A gradient with a few dots, so the photo reads as one.
    static func photo(_ from: UIColor, _ to: UIColor) -> UIImage {
        let size = CGSize(width: 540, height: 720)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [from.cgColor, to.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero,
                                                     end: CGPoint(x: size.width, y: size.height), options: [])
            }
            UIColor.white.withAlphaComponent(0.5).setFill()
            for index in 0..<8 {
                let origin = CGPoint(x: CGFloat((index * 137) % 540), y: CGFloat((index * 211) % 720))
                UIBezierPath(ovalIn: CGRect(origin: origin, size: CGSize(width: 70, height: 70))).fill()
            }
        }
    }
}
