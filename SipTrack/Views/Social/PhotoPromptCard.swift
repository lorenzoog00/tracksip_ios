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

/// The invitation after a drink added from the hub: the camera inside a ring that runs
/// down over `PhotoPrompt.visibleSeconds`, what was added, then Not now and Take photo.
/// Calls `onDismiss` when the ring runs out, except under VoiceOver, where it stays until
/// a button is pressed.
struct PhotoPromptCard: View {
    let title: String
    let message: String
    let onTakePhoto: () -> Void
    let onDismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// What is left of the countdown, from 1 down to 0.
    @State private var ringLeft: CGFloat = 1
    /// A button was pressed, so the countdown must not dismiss as well.
    @State private var answered = false
    @AccessibilityFocusState private var textFocused: Bool

    private static let cameraSize: CGFloat = 46
    private static let ringSize: CGFloat = 56
    private static let ringWidth: CGFloat = 2.5
    private static let radius: CGFloat = 20
    /// About where the camera sits in the card: the card grows out of it and folds back
    /// into it.
    static let cameraAnchor = UnitPoint(x: 0.12, y: 0.3)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                camera
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(AppColors.text)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityFocused($textFocused)
            }
            buttons
        }
        .padding(16)
        .background(AppColors.surfaceElevated, in: RoundedRectangle(cornerRadius: Self.radius))
        .overlay {
            RoundedRectangle(cornerRadius: Self.radius)
                .strokeBorder(AppColors.accent, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
        // VoiceOver stays on the card until one of its buttons is pressed.
        .accessibilityAddTraits(.isModal)
        .onAppear { Haptics.shared.play(.light) }
        // Cancelled with the card: a button, a newer drink, or the hub going away.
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

// MARK: - Overlay

/// Where the invitation sits: near the bottom of the hub, over a slightly dimmed feed,
/// above the feed and under RootView's notices. It waits while any notice is up (usually
/// the "Heads up" for this very drink), so it never hides or races a safety warning, and
/// the card, with its countdown, only starts once nothing is in front of it. The feed
/// stays usable behind it.
struct PhotoPromptOverlay: View {
    /// The open invitation. Cleared by either button, the countdown, the night ending or
    /// leaving Social.
    @Binding var request: PhotoPromptRequest?
    /// "Take photo": open the hub's camera for this night.
    let onTakePhoto: (PhotoPromptRequest) -> Void

    @EnvironmentObject var appState: AppState
    @ObservedObject private var notices = NoticeCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The invitation on screen: the open one, once no notice is up.
    private var shown: PhotoPromptRequest? {
        notices.current == nil ? request : nil
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if shown != nil {
                Color.black.opacity(0.3)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            if let shown {
                let copy = PhotoPrompt.copy(drinkName: shown.drinkName, incognito: shown.incognito)
                PhotoPromptCard(
                    title: copy.title,
                    message: copy.message,
                    onTakePhoto: {
                        request = nil
                        onTakePhoto(shown)
                    },
                    // Only this card's own invitation: never one for a newer drink.
                    onDismiss: {
                        if request?.id == shown.id { request = nil }
                    }
                )
                // A newer drink is a new card, so its countdown starts over.
                .id(shown.id)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .transition(cardTransition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(cardAnimation, value: shown?.id)
        // A photo can only go to a running night.
        .onChange(of: appState.activeEvent?.id) { _, id in
            if let open = request, open.eventId != id { request = nil }
        }
        // Social stays alive behind Nights; don't leave an old invitation waiting there.
        .onChange(of: appState.selectedTab) { _, tab in
            if tab != .social, request != nil { request = nil }
        }
    }

    /// Grows out of the camera with a spring and folds back into it; a fade under
    /// Reduce Motion.
    private var cardTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .scale(scale: 0.2, anchor: PhotoPromptCard.cameraAnchor).combined(with: .opacity)
    }

    private var cardAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.8)
    }
}
