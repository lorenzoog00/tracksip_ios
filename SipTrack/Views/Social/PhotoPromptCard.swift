import SwiftUI
import UIKit

// MARK: - Copy

/// What the photo invitation says, and how long it stays up. It invites the moment and
/// never celebrates the drink (App Store 1.4.3): no counts, no praise.
nonisolated enum PhotoPrompt {
    /// How long the invitation stays before folding away on its own.
    static let visibleSeconds: Double = 10

    /// "Margarita added", then where the photo goes.
    static func copy(drinkName: String, incognito: Bool) -> (title: String, message: String) {
        let message = incognito
            ? "Snap the moment? It stays on your phone."
            : "Snap the moment? It posts to your friends."
        return (title: "\(drinkName) added", message: message)
    }
}

/// The drink an invitation is for. A new value per drink, so a second drink starts the
/// invitation over.
struct PhotoPromptRequest: Identifiable {
    let id = UUID()
    let drinkName: String
    let eventId: String
    let incognito: Bool
}

// MARK: - Card

/// The invitation after a drink added from the hub, shown in the hub card in place of its
/// camera button: the camera inside a ring that runs down over
/// `PhotoPrompt.visibleSeconds`, what was added, then Not now and Take photo. Calls
/// `onDismiss` when the ring runs out, except under VoiceOver, where it stays until a
/// button is pressed.
struct PhotoPromptCard: View {
    let title: String
    let message: String
    /// Where the camera button's circle and outline morph into this card's; nil under
    /// Reduce Motion.
    var morphNamespace: Namespace.ID? = nil
    let onTakePhoto: () -> Void
    let onDismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// What is left of the countdown, from 1 down to 0.
    @State private var ringLeft: CGFloat = 1
    /// A button was pressed, so the countdown must not dismiss as well.
    @State private var answered = false
    @AccessibilityFocusState private var textFocused: Bool

    /// The camera circles (the button's and this card's) morph into each other.
    static let cameraMorphID = "photoPrompt.camera"
    /// The camera button's outline grows into this card's background.
    static let cardMorphID = "photoPrompt.card"

    private static let cameraSize: CGFloat = 46
    private static let ringSize: CGFloat = 56
    private static let ringWidth: CGFloat = 2.5
    private static let radius: CGFloat = 16

    var body: some View {
        VStack(spacing: 0) {
            camera

            VStack(spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(AppColors.text)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(AppColors.textSecondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
            .accessibilityElement(children: .combine)
            .accessibilityFocused($textFocused)

            buttons
                .padding(.top, 14)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: Self.radius)
                .fill(AppColors.surfaceElevated)
                .overlay {
                    RoundedRectangle(cornerRadius: Self.radius)
                        .strokeBorder(AppColors.accent, lineWidth: 1)
                }
                .photoPromptMorph(Self.cardMorphID, in: morphNamespace)
        }
        // VoiceOver stays on the card until one of its buttons is pressed.
        .accessibilityAddTraits(.isModal)
        .onAppear { Haptics.shared.play(.light) }
        // Cancelled with the card: a button, a newer drink, a notice, or the hub going away.
        .task { await runCountdown() }
    }

    /// The accent camera inside the countdown ring.
    private var camera: some View {
        ZStack {
            Circle()
                .stroke(AppColors.accent.opacity(0.18), lineWidth: Self.ringWidth)
            Circle()
                .trim(from: 0, to: ringLeft)
                .stroke(AppColors.accent, style: StrokeStyle(lineWidth: Self.ringWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "camera.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: Self.cameraSize, height: Self.cameraSize)
                .background(AppColors.accent, in: Circle())
                .photoPromptMorph(Self.cameraMorphID, in: morphNamespace)
        }
        .frame(width: Self.ringSize, height: Self.ringSize)
        .accessibilityHidden(true)
    }

    /// Side by side, Take photo on the right; stacked at accessibility text sizes, Take
    /// photo on top.
    @ViewBuilder
    private var buttons: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 10) {
                takePhotoButton
                notNowButton
            }
        } else {
            HStack(spacing: 10) {
                notNowButton
                takePhotoButton
            }
        }
    }

    private var notNowButton: some View {
        Button { answer(onDismiss) } label: {
            Text("Not now")
                .font(.headline)
                .foregroundStyle(AppColors.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay {
                    Capsule().strokeBorder(AppColors.textTertiary, lineWidth: 1.5)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(HubCardPressStyle())
    }

    private var takePhotoButton: some View {
        Button { answer(onTakePhoto) } label: {
            Text("Take photo")
                .font(.headline)
                .foregroundStyle(.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(
                    LinearGradient(
                        colors: [AppColors.accentWarm, AppColors.accent],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: Capsule()
                )
                .contentShape(Capsule())
        }
        .buttonStyle(HubCardPressStyle())
    }

    private func answer(_ action: () -> Void) {
        guard !answered else { return }
        answered = true
        action()
    }

    /// Runs the ring down, then dismisses. Under VoiceOver the ring stays full, VoiceOver
    /// moves onto the card and reads it, and nothing is dismissed for the person.
    private func runCountdown() async {
        if UIAccessibility.isVoiceOverRunning {
            await focusForVoiceOver()
            return
        }
        withAnimation(.linear(duration: PhotoPrompt.visibleSeconds)) { ringLeft = 0 }
        do {
            try await Task.sleep(for: .seconds(PhotoPrompt.visibleSeconds))
        } catch {
            return
        }
        guard !answered else { return }
        // VoiceOver came on during the countdown: wait for a button after all.
        if UIAccessibility.isVoiceOverRunning {
            ringLeft = 1
            await focusForVoiceOver()
            return
        }
        answer(onDismiss)
    }

    private func focusForVoiceOver() async {
        // Let the card land first, or VoiceOver can miss the move.
        do {
            try await Task.sleep(for: .milliseconds(400))
        } catch {
            return
        }
        textFocused = true
    }
}

extension View {
    /// `matchedGeometryEffect` in the given namespace, or nothing without one (Reduce
    /// Motion), where the camera button and the invitation cross-fade instead.
    @ViewBuilder
    func photoPromptMorph(_ id: String, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            matchedGeometryEffect(id: id, in: namespace)
        } else {
            self
        }
    }
}
