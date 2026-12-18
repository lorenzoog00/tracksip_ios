import SwiftUI

/// Both reactions as pills under a photo, each with its count, mine marked: a tap reacts
/// with it, and a tap on mine takes it back. The owner of the photo can react too.
struct ReactionPills: View {
    let counts: [Reaction: Int]
    let mine: Reaction?
    /// A double tap on the photo reacted: that pill pulses once.
    var bump: ReactionBump? = nil
    let onReact: (Reaction) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.socialServices) private var services
    /// Bumped to pulse a pill, and to send a burst out of it.
    @State private var pulses: [Reaction: Int] = [:]
    @State private var bursts: [Reaction: Int] = [:]

    var body: some View {
        HStack(spacing: DSSpacing.xs) {
            ForEach(Reaction.allCases) { reaction in
                pill(reaction)
            }
        }
        .fixedSize()
        .animation(change, value: counts)
        .animation(change, value: mine)
        .onChange(of: bump) { _, bump in
            if let bump, !reduceMotion { pulses[bump.reaction, default: 0] &+= 1 }
        }
    }

    private func pill(_ reaction: Reaction) -> some View {
        let count = counts[reaction] ?? 0
        let isMine = mine == reaction
        return Button { react(reaction) } label: {
            HStack(spacing: DSSpacing.xxs) {
                Text(reaction.emoji)
                    .dsText(.body)
                if count > 0 {
                    Text("\(count)")
                        .dsText(.footnote, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(isMine ? DSColor.textPrimary : DSColor.textSecondary)
                        .contentTransition(.numericText(value: Double(count)))
                }
            }
            .keyframeAnimator(initialValue: 1.0, trigger: pulses[reaction] ?? 0) { content, scale in
                content.scaleEffect(scale)
            } keyframes: { _ in
                KeyframeTrack {
                    SpringKeyframe(1.3, duration: 0.17, spring: .bouncy)
                    SpringKeyframe(1, duration: 0.35)
                }
            }
            .socialPill(selected: isMine)
            .overlay { ReactionBurst(color: reaction.tint, trigger: bursts[reaction] ?? 0) }
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityLabel("\(reaction.spokenName), \(count)")
        .accessibilityValue(isMine ? "Your reaction" : "")
    }

    /// The same reaction takes it back, another replaces it: the counts move at once.
    private func react(_ reaction: Reaction) {
        services.haptic(.selection)
        if mine != reaction && !reduceMotion {
            pulses[reaction, default: 0] &+= 1
            bursts[reaction, default: 0] &+= 1
        }
        onReact(reaction)
    }

    private var change: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.68)
    }
}

extension View {
    /// The look of a pill under a post: a reaction, or the comments. `selected` marks mine.
    /// It grows with the text and takes touches over 44 pt.
    func socialPill(selected: Bool = false) -> some View {
        lineLimit(1)
            .foregroundStyle(DSColor.textSecondary)
            .padding(.horizontal, DSSpacing.s)
            .padding(.vertical, DSSpacing.xxs)
            .frame(minHeight: DSSize.pill)
            .background(selected ? DSColor.surfaceRaised : DSColor.surface, in: Capsule())
            .overlay {
                Capsule().strokeBorder(selected ? DSColor.textSecondary : DSColor.separator,
                                       lineWidth: DSSize.hairline)
            }
            .dsTouchTarget(height: DSSize.pill)
    }
}

/// A short ring of particles flying out of a reaction, in its colour, each time `trigger`
/// changes. Nothing shows between bursts.
private struct ReactionBurst: View {
    let color: Color
    let trigger: Int

    var body: some View {
        // A new shot for each trigger, which plays once as it appears.
        if trigger > 0 {
            BurstShot(color: color)
                .id(trigger)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct BurstShot: View {
    let color: Color
    @State private var progress = 0.0

    private static let particles = 10
    private static let distance = DSSpacing.xl

    var body: some View {
        burst(progress)
            .onAppear {
                withAnimation(.easeOut(duration: 0.6)) { progress = 1 }
            }
    }

    private func burst(_ progress: Double) -> some View {
        let reach = Self.distance * CGFloat(progress)
        return ZStack {
            Circle()
                .stroke(color.opacity(0.7 * (1 - progress)), lineWidth: DSSize.hairline)
                .frame(width: DSSize.pill, height: DSSize.pill)
                .scaleEffect(CGFloat(0.4 + 1.3 * progress))
            ForEach(0..<Self.particles, id: \.self) { index in
                let angle = Double(index) / Double(Self.particles) * 2 * Double.pi
                Circle()
                    .fill(color)
                    .frame(width: DSSize.dot / 2, height: DSSize.dot / 2)
                    .offset(x: CGFloat(cos(angle)) * reach, y: CGFloat(sin(angle)) * reach)
                    .opacity(1 - progress)
            }
        }
    }
}
