import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// A recap photo whose small one is edited on the page, into
/// `build/screenshots/recap-shot-edit/after/`, and what the edits do to the video's photo.
@Suite(.serialized)
@MainActor
struct RecapShotEditScreenshotTests {
    @Test func rendersEveryState() async throws {
        let model = MorningRecapScreenshotTests.model()
        let id = model.photos[0].id
        let parts = (main: Self.solid(.systemTeal, CGSize(width: 900, height: 1200)),
                     inset: Self.solid(.systemPink, CGSize(width: 450, height: 600)))
        func page(_ edit: RecapShotEdit = .init()) -> AnyView {
            AnyView(MorningRecapContent(model: model, actions: .init(share: {}), loadPhoto: MorningRecapScreenshotTests.photo,
                                        edits: .constant([id: edit]), loadParts: { _ in parts }))
        }
        try await ScreenshotRig.shoot([
            ("typical", page()),
            ("moved-swapped", page(RecapShotEdit(corner: .bottomTrailing, swapped: true))),
            ("removed", page(RecapShotEdit(keepsInset: false))),
        ], into: "recap-shot-edit/after") { view, text, scene in
            try await ScreenshotRig.draw(view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                                         height: ScreenshotRig.phoneHeight, in: scene, settle: .seconds(1))
        }
    }

    @Test func theSmallPhotoSitsWhereThePagesFrameDrawsThePhoto() {
        let page = CGSize(width: 393, height: 852)
        let rect = RecapShotInset.photoRect(CGSize(width: 900, height: 1200), in: page)
        #expect(rect.width == 393)
        #expect(abs(rect.midY - page.height / 2) < 0.001)
        #expect(RecapShotInset.photoRect(CGSize(width: 1080, height: 2340), in: page).height >= page.height)
    }

    @Test func anEditMovesSwapsOrDropsTheSmallPhoto() throws {
        let main = Self.solid(.blue, CGSize(width: 360, height: 480)), inset = Self.solid(.red, CGSize(width: 90, height: 120))
        let size = main.size
        let topLeft = DualCaptureLayout.insetRect(in: size)
        func colour(_ image: UIImage, at point: CGPoint) -> UIColor { Self.pixel(image, point) }
        let corner = CGPoint(x: size.width - topLeft.midX, y: size.height - topLeft.midY)

        let moved = RecapShotEdit(corner: .bottomTrailing).image(main: main, inset: inset)
        #expect(Self.isRed(colour(moved, at: corner)))
        #expect(Self.isBlue(colour(moved, at: CGPoint(x: topLeft.midX, y: topLeft.midY))))

        let dropped = RecapShotEdit(keepsInset: false).image(main: main, inset: inset)
        #expect(Self.isBlue(colour(dropped, at: CGPoint(x: topLeft.midX, y: topLeft.midY))))

        let swapped = RecapShotEdit(swapped: true, keepsInset: false).image(main: main, inset: inset)
        #expect(Self.isRed(colour(swapped, at: CGPoint(x: swapped.size.width / 2, y: swapped.size.height / 2))))
        #expect(RecapShotEdit() == RecapShotEdit(corner: .topLeading, swapped: false, keepsInset: true))
    }

    @Test func aShotsTwoPhotosAreKeptBesideItAndGoWithIt() async throws {
        let eventId = "parts-\(UUID().uuidString)"
        defer { NightPhotoStore.deleteAll(eventId: eventId) }
        let asset = try #require(NightPhotoStore.save(Self.solid(.green, CGSize(width: 300, height: 400)), eventId: eventId))
        let jpegs = try #require(NightPhotoStore.partJPEGs(main: Self.solid(.blue, CGSize(width: 300, height: 400)),
                                                           inset: Self.solid(.red, CGSize(width: 90, height: 120))))
        #expect(NightPhotoStore.partJPEGs(main: Self.solid(.blue, CGSize(width: 30, height: 40)), inset: nil) == nil)
        NightPhotoStore.saveParts(main: jpegs.main, inset: jpegs.inset, for: asset.id)
        // The parts are not photos of the night.
        #expect(NightPhotoStore.assets(eventId: eventId).map(\.id) == [asset.id])
        let parts = try #require(await NightPhotoStore.parts(for: asset.id))
        #expect(parts.inset.size.width < parts.main.size.width)
        NightPhotoStore.delete(id: asset.id)
        #expect(await NightPhotoStore.parts(for: asset.id) == nil)
    }

    static func solid(_ color: UIColor, _ size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size, format: .init(for: .init(displayScale: 1))).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    static func pixel(_ image: UIImage, _ point: CGPoint) -> UIColor {
        let cropped = image.cgImage!.cropping(to: CGRect(x: Int(point.x * image.scale), y: Int(point.y * image.scale),
                                                          width: 1, height: 1))!
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UIColor(red: CGFloat(bytes[0]) / 255, green: CGFloat(bytes[1]) / 255, blue: CGFloat(bytes[2]) / 255, alpha: 1)
    }

    static func isRed(_ c: UIColor) -> Bool { var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0; c.getRed(&r, green: &g, blue: &b, alpha: &a); return r > 0.8 && b < 0.3 }
    static func isBlue(_ c: UIColor) -> Bool { var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0; c.getRed(&r, green: &g, blue: &b, alpha: &a); return b > 0.8 && r < 0.3 }
}
