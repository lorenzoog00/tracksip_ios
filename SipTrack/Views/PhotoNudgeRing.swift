import SwiftUI

/// Round the tab bar's camera for a while after a drink: a gold ring with a soft ring
/// breathing out of it, or the ring alone under Reduce Motion. Never in the way of a tap.
struct PhotoNudgeRing: View {
    let pulses: Bool
    /// Just outside the camera.
    var diameter: CGFloat = 60
    /// How far the soft ring grows before it is gone.
    var pulseScale: CGFloat = 1.3
    @State private var pulsing = false

    var body: some View {
        ZStack {
            if pulses {
                Circle()
                    .stroke(AppColors.accent.opacity(0.55), lineWidth: 2)
                    .scaleEffect(pulsing ? pulseScale : 1)
                    .opacity(pulsing ? 0 : 1)
            }
            Circle()
                .strokeBorder(AppColors.accent, lineWidth: 2)
        }
        .frame(width: diameter, height: diameter)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard pulses else { return }
            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { pulsing = true }
        }
    }
}
