import SwiftUI

/// The camera cover once its night is gone: black, with Close, and it closes itself once
/// the cover has finished coming up. Closing it from `onAppear`, mid-presentation, was
/// ignored and stranded a black screen with no way out.
struct NightGoneCover: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close camera")
            .padding(.horizontal, 8)
            .padding(.top, 4)
        }
        .statusBarHidden(true)
        .task {
            // Past the cover's own presentation, which drops a dismiss made during it.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            dismiss()
        }
    }
}

/// A light press: dims and shrinks a touch, without the shrink under Reduce Motion.
/// Shared by the tab bar's centre button, the live night pill, the Live now row and the
/// night camera.
struct HubCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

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
