import SwiftUI

/// Round the tab bar's camera for a while after a drink: a gold ring with a soft ring
/// breathing out of it, or the ring alone under Reduce Motion. Never in the way of a tap.
struct PhotoNudgeRing: View {
    let pulses: Bool
    /// Just outside the camera.
    let diameter: CGFloat
    /// How far the soft ring grows before it is gone.
    let pulseScale: CGFloat
    @State private var pulsing = false
    /// One breath of the soft ring, for as long as the ring is up.
    private static let breath = Animation.easeOut(duration: 1.8).repeatForever(autoreverses: false)

    var body: some View {
        ZStack {
            if pulses {
                Circle()
                    .stroke(DSColor.accent.opacity(0.55), lineWidth: DSSize.progressLine)
                    .scaleEffect(pulsing ? pulseScale : 1)
                    .opacity(pulsing ? 0 : 1)
            }
            Circle()
                .strokeBorder(DSColor.accent, lineWidth: DSSize.progressLine)
        }
        .frame(width: diameter, height: diameter)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard pulses else { return }
            withAnimation(Self.breath) { pulsing = true }
        }
    }
}
