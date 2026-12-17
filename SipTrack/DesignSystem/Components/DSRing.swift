import SwiftUI

/// A ring that fills with a share of something, round the one number a screen is about.
/// The line is white on a quiet track: what the number means colours the number, not the
/// ring. It grows with the text size as the number in it does. VoiceOver reads the middle
/// only.
///
///     DSRing(progress: 3.0 / 7.0) {
///         Text("12").dsText(.display)
///     }
struct DSRing<Center: View>: View {
    private let progress: Double
    private let center: Center
    /// Follows the same system style as `DSTextStyle.display`, the number's.
    @ScaledMetric(relativeTo: .largeTitle) private var diameter: CGFloat = DSSize.ring

    /// - Parameter progress: The share filled, 0 to 1. Animates when it changes inside
    ///   an animation.
    init(progress: Double, @ViewBuilder center: () -> Center) {
        self.progress = progress
        self.center = center()
    }

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(DSColor.surface, lineWidth: DSSize.ringLine)
                .accessibilityHidden(true)
            // Drawn on the middle of the track, so both lines cover the same band.
            Circle()
                .inset(by: DSSize.ringLine / 2)
                .trim(from: 0, to: DSRingLayout.filled(progress))
                .stroke(DSColor.textPrimary, style: StrokeStyle(lineWidth: DSSize.ringLine, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .accessibilityHidden(true)
            center
                .frame(maxWidth: DSRingLayout.centerWidth(diameter: diameter))
        }
        .frame(width: diameter, height: diameter)
    }
}

nonisolated enum DSRingLayout {
    /// The room for what is in the middle: the ring less its line and a gap, both sides.
    static func centerWidth(diameter: CGFloat) -> CGFloat {
        max(0, diameter - 2 * (DSSize.ringLine + DSSpacing.s))
    }

    /// The share drawn: never less than nothing or more than the whole ring.
    static func filled(_ progress: Double) -> CGFloat {
        guard progress.isFinite else { return 0 }
        return CGFloat(min(1, max(0, progress)))
    }
}
