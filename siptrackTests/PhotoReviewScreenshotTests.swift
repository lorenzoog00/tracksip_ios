import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws Review photos from hand-made models, each at the default text size and at AX3, into
/// `photo-review/after/` of the `screenshots` artifact.
@Suite(.serialized)
@MainActor
struct PhotoReviewScreenshotTests {
    @Test func rendersEveryState() async throws {
        let photo = try Self.photoFile()
        try await ScreenshotRig.shoot([
            ("typical", AnyView(PhotoReviewContent(model: Self.typical(photo: photo)))),
            ("loading", AnyView(PhotoReviewContent(model: .init(isLoading: true, loadError: nil, rows: [])))),
            ("empty", AnyView(PhotoReviewContent(model: .init(isLoading: false, loadError: nil, rows: [])))),
            ("refused", AnyView(PhotoReviewContent(model: .init(isLoading: false,
                                                                loadError: PhotoReviewFailure.notAdmin.message,
                                                                rows: [])))),
        ], into: "photo-review/after", settle: .seconds(1))
    }

    /// One card in each state: a ready photo, one regenerating, a failed one whose last
    /// action failed too, and two with no photo.
    private static func typical(photo: URL) -> PhotoReviewContent.Model {
        func item(_ id: String, _ name: String, kind: String = "breakfast", countries: [String] = ["MX"],
                  url: URL? = nil, status: PendingPhotoStatus) -> PendingPhoto {
            PendingPhoto(id: id, name: name, kind: kind, countries: countries, photoUrl: url, photoStatus: status)
        }
        return PhotoReviewContent.Model(isLoading: false, loadError: nil, rows: [
            PhotoReviewRow(item: item("chilaquiles", "Chilaquiles verdes with a fried egg and crema", url: photo,
                                status: .ready)),
            PhotoReviewRow(item: item("toast", "Avocado toast", countries: ["US", "MX"], url: photo, status: .ready),
                           running: .regenerate),
            PhotoReviewRow(item: item("walk", "Slow walk in the park", kind: "activity", countries: ["*"],
                                status: .failed),
                           error: PhotoReviewFailure.itemGone.message),
            PhotoReviewRow(item: item("porridge", "Porridge", countries: [], status: .capped)),
            PhotoReviewRow(item: item("eggs", "Scrambled eggs", status: .generating), running: .reject),
        ])
    }

    /// A plain picture on disk, so the ready cards show a photo without the network.
    private static func photoFile() throws -> URL {
        let size = CGSize(width: 400, height: 300)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.systemOrange.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 120, y: 70, width: 160, height: 160))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("photo-review-sample.png")
        try #require(image.pngData()).write(to: url, options: .atomic)
        return url
    }
}
