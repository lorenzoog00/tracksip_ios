import SwiftUI
import Testing
@testable import siptrack

/// Draws the top of the night screen, the BAC in its stage's colour, at Buzzed, Drunk and
/// Danger, and a driving night with its limit line, each at the default text size and at AX3,
/// into `build/screenshots/night-hero/`,
/// which is `night-hero/` of the `screenshots` artifact. CI runs the files that name that
/// folder. The first CI run of a change to it is the "before".
@Suite(.serialized)
@MainActor
struct NightHeroScreenshotTests {
    private static var profile: UserProfile {
        var profile = UserProfile()
        profile.weightKg = 80
        profile.sex = .male
        profile.birthYear = 1990
        return profile
    }

    private static func hero(_ bac: Double, limit: Double? = nil) -> AnyView {
        AnyView(
            NightGlass(bac: bac, profile: profile, limit: limit, pours: 0, height: 230, isOnScreen: false)
                .padding(.vertical, DSSpacing.l)
        )
    }

    @Test func rendersTheHeroAtThreeStages() async throws {
        try await ScreenshotRig.shoot([
            ("buzzed", Self.hero(0.04)),
            ("drunk", Self.hero(0.19)),
            ("danger", Self.hero(0.36)),
            ("driving", Self.hero(0.03, limit: 0.05)),
        ], into: "night-hero")
    }
}
