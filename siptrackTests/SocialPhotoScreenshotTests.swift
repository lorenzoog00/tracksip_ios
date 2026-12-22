import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// A friend's post photo in the states BeReal has: the small photo in each corner it settles
/// in after a drag, and the big photo pinched with the small one out of sight. Into
/// `build/screenshots/social/photo/`.
@Suite(.serialized)
@MainActor
struct SocialPhotoScreenshotTests {
    private static let services = SocialServices(
        cachedPhoto: { source, _ in SocialShots.photos[source.postedURL] }
    )

    @Test func rendersTheMovedAndPinchedPhoto() async throws {
        let connected = await SocialShots.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let night = SocialShots.night(startedMinutesAgo: 95, peak: 0.062)
        let post = SocialShots.post("photo-ana", by: SocialShots.ana, night: night, minutesAgo: 4,
                                    drink: "Margarita", icon: "wine-outline", number: 3, bac: 0.061).post
        func photo(_ corner: PostInsetCorner, pinched: Bool = false) -> some View {
            PostPhoto(post: post, accessibilityText: "", pop: 0, onDoubleTap: {}, onZoom: { _ in },
                      startCorner: corner, startsPinched: pinched)
                .scaleEffect(pinched ? 1.6 : 1, anchor: .center)
                .padding(DSSpacing.m)
                .environment(\.socialServices, Self.services)
        }
        let shots: [(String, AnyView)] = [
            ("inset-top-trailing", AnyView(photo(.topTrailing))),
            ("inset-bottom-trailing", AnyView(photo(.bottomTrailing))),
            ("inset-bottom-leading", AnyView(photo(.bottomLeading))),
            ("pinched", AnyView(photo(.topLeading, pinched: true))),
        ]
        for (name, view) in shots {
            let image = try await SocialShots.render(view, text: .large, height: 540, in: scene)
            try SocialShots.save(image, as: "\(name).png", in: "photo")
        }
    }
}
