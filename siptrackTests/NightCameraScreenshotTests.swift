import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// The night camera in each of its states, its live picture a still in its place: posting
/// to friends, an incognito night, the one-time notice, the permission asked and denied, no
/// camera; the preview after the shutter in each of its states; and the cover of a night
/// that is gone. Into `build/screenshots/camera/after/`.
@Suite(.serialized)
@MainActor
struct NightCameraScreenshotTests {
    @Test func rendersTheCamera() async throws {
        let stamp = PhotoStamp(drinkName: "Margarita", drinkIcon: "wine-outline", drinkNumber: 3, bac: 0.061)
        let still = Self.photo(.systemIndigo, .systemOrange)
        let inset = Self.photo(.systemTeal, .systemPink)
        func camera(_ model: NightCameraContent.Model) -> AnyView {
            AnyView(NightCameraContent(model: model) { size in
                AnyView(ZStack(alignment: .topLeading) {
                    Image(uiImage: still).resizable().scaledToFill().frame(width: size.width, height: size.height)
                    let rect = DualCaptureLayout.insetRect(in: size)
                    Image(uiImage: inset).resizable().scaledToFill().frame(width: rect.width, height: rect.height)
                        .clipShape(RoundedRectangle(cornerRadius: DSRadius.control))
                        .offset(x: rect.minX, y: rect.minY)
                }
                .clipped())
            })
        }
        try await Self.shoot([
            ("camera", camera(.init(stage: .camera, stamp: stamp, isCapturing: false))),
            ("camera-capturing", camera(.init(stage: .camera, stamp: stamp, canShoot: false, isCapturing: true))),
            ("camera-incognito", camera(.init(stage: .camera, stamp: stamp, privateLine: PhotoPosting.incognitoLine,
                                              isCapturing: false, isFlashOn: true))),
            ("camera-paused", camera(.init(stage: .camera, stamp: stamp, canShoot: false, isCapturing: false,
                                           hasFront: false, isFlashAvailable: false, isPaused: true))),
            ("notice", camera(.init(stage: .camera, stamp: stamp, noticeOwed: true, canShoot: false,
                                    isCapturing: false))),
            ("permission", camera(.init(stage: .permission(denied: false), stamp: stamp, isCapturing: false))),
            ("permission-denied", camera(.init(stage: .permission(denied: true), stamp: stamp, isCapturing: false))),
            ("no-camera", camera(.init(stage: .init(access: .noCamera, cameraStatus: .idle), stamp: stamp,
                                       isCapturing: false))),
        ], into: "camera/after")
    }

    @Test func showsWhatItsPermissionAndCamerasAllow() {
        typealias Stage = NightCameraContent.Model.Stage
        #expect(Stage(access: .authorized, cameraStatus: .running) == .camera)
        #expect(Stage(access: .authorized, cameraStatus: .idle) == .camera)
        #expect(Stage(access: .authorized, cameraStatus: .unavailable)
                    == .unavailable(title: "The camera couldn't start", detail: "Close it and try again."))
        #expect(Stage(access: .notDetermined, cameraStatus: .idle) == .permission(denied: false))
        #expect(Stage(access: .denied, cameraStatus: .idle) == .permission(denied: true))
        #expect(Stage(access: .noCamera, cameraStatus: .idle) == .unavailable(title: "No camera on this device", detail: nil))
    }

    /// The shutter dims while it can't be used, but not on every photo while its own shot is out.
    @Test func dimsTheShutterOnlyWhenItIsNotTakingAPhoto() {
        func opacity(canShoot: Bool, isCapturing: Bool) -> Double {
            NightCameraContent.Model(stage: .camera, stamp: PhotoStamp(drinkName: "Beer", drinkIcon: "beer-outline", drinkNumber: 1, bac: 0.02),
                                     canShoot: canShoot, isCapturing: isCapturing).shutterOpacity
        }
        #expect(opacity(canShoot: true, isCapturing: false) == 1)
        #expect(opacity(canShoot: false, isCapturing: true) == 1)
        #expect(opacity(canShoot: false, isCapturing: false) == DSOpacity.disabled)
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
        // What a tap on the small photo does, which the still screens can't show.
        pages.append(("preview-swapped", AnyView(SwappedPhotos(shot: shot))))
        pages.append(("night-gone", AnyView(NightGoneCover())))
        try await Self.shoot(pages, into: "camera/after")
    }

    /// The preview's two photos as a tap on the small one leaves them: they trade frames and
    /// nothing else on the screen moves.
    private struct SwappedPhotos: View {
        let shot: TakenShot

        var body: some View {
            // The 3:4 frame the column gives the photo on a phone this wide.
            let size = CGSize(width: ScreenshotRig.width, height: ScreenshotRig.width * 4 / 3)
            DualPhoto(size: size, hasInset: true, swapped: .constant(true), whole: .constant(false),
                      corner: .constant(.topLeading), movableInset: false) { main, _ in
                Image(uiImage: main ? shot.main : shot.inset ?? shot.main)
                    .resizable()
                    .scaledToFill()
            }
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.photo, style: .continuous))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DSColor.background)
        }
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
