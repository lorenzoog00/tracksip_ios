import SwiftUI

/// The green dot that breathes while a night is live: it swells and dims while a soft ring
/// spreads out of it. Still under Reduce Motion.
struct LiveDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false
    /// One breath in, or out.
    private static let breath: TimeInterval = 1.1

    var body: some View {
        ZStack {
            if !reduceMotion {
                Circle()
                    .stroke(DSColor.success.opacity(pulsing ? 0 : 0.6), lineWidth: DSSize.hairline)
                    .scaleEffect(pulsing ? 2.4 : 1)
            }
            Circle()
                .fill(DSColor.success)
                .scaleEffect(reduceMotion || !pulsing ? 1 : 0.85)
                .opacity(reduceMotion || !pulsing ? 1 : 0.45)
        }
        .frame(width: DSSize.dot, height: DSSize.dot)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: Self.breath).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
        .accessibilityHidden(true)
    }
}

/// A post still loading, in a post's shape: the avatar's circle, a bar for the name and the
/// 3:4 photo, with one slow sweep across them (still under Reduce Motion). "Loading" for
/// VoiceOver.
struct PostSkeletonCard: View {
    var body: some View {
        bones
            .overlay {
                SkeletonSweepBand()
                    .mask { bones }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading")
    }

    private var bones: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            HStack(spacing: DSSpacing.s) {
                Circle()
                    .fill(DSColor.surfaceRaised)
                    .frame(width: DSSize.avatar, height: DSSize.avatar)
                Capsule()
                    .fill(DSColor.surfaceRaised)
                    .frame(width: DSSize.carouselCardWidth * 0.8, height: DSSpacing.s)
            }
            RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                .fill(DSColor.surface)
                .aspectRatio(3 / 4, contentMode: .fit)
                .frame(maxWidth: .infinity)
        }
    }
}

/// The loading sweep's band, filling what it is laid over and running past its edges, so
/// mask or clip it to the shapes it lights. Left out under Reduce Motion.
struct SkeletonSweepBand: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !reduceMotion {
            GeometryReader { geometry in
                let width = geometry.size.width
                let band = SkeletonSweep.bandWidth(for: width)
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
                    let phase = SkeletonSweep.phase(at: context.date.timeIntervalSinceReferenceDate)
                    LinearGradient(colors: [.white.opacity(0), .white.opacity(SkeletonSweep.highlightOpacity),
                                            .white.opacity(0)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: band, height: geometry.size.height)
                        .offset(x: SkeletonSweep.bandOffset(phase: phase, width: width, band: band))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
