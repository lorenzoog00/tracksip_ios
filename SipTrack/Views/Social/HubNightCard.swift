import SwiftUI

// MARK: - Post control

/// Which control floats at the bottom of the Social hub, and what it says about where a
/// photo goes.
nonisolated enum HubPostControlState: Equatable {
    /// A night is running, incognito included: the camera.
    case camera
    /// No night: "Start a night to post".
    case startNight

    static func `for`(nightRunning: Bool) -> HubPostControlState {
        nightRunning ? .camera : .startNight
    }

    /// VoiceOver's hint on the camera: "Photos stay on your phone" on an incognito night or
    /// without a username, where nothing posts; empty when the photo posts.
    static func cameraHint(isIncognito: Bool, hasUsername: Bool) -> String {
        PhotoPosting.posts(isIncognito: isIncognito, hasUsername: hasUsername) ? "" : "Photos stay on your phone"
    }

    /// The caption over the camera when its photos stay on the phone, saying why (the night
    /// camera's own line); nil when they post.
    static func caption(isIncognito: Bool, hasUsername: Bool) -> String? {
        PhotoPosting.privateLine(isIncognito: isIncognito, hasUsername: hasUsername)
    }
}

/// The one control floating at the bottom centre of the Social hub, whatever the scroll.
/// With a night running (incognito too): a round white camera that opens the night camera,
/// with a small caption over it when its photos stay on the phone. With none: "Start a night
/// to post", which opens the new-night sheet and turns into the camera once the night has
/// started. It presents both itself, from a view that stays while the control hides, so
/// hiding it never takes them down. Toasts sit above it while it shows.
struct HubPostControl: View {
    /// Social is on screen with nothing of the hub's own over it, so the control shows. Its
    /// own sheet and camera don't hide it: it is still there, toasts above it, as they close.
    let isShown: Bool
    /// The room the control takes along the bottom, its margin included, for the space kept
    /// under the scroll above it. The last height measured stays while it is hidden.
    @Binding var room: CGFloat
    /// True while the new-night sheet or the camera is up or still closing, so the hub knows
    /// a pushed thread can't present over it directly, and doesn't swap the screen holding
    /// this control until its onDismiss has run.
    var onCoveredChange: (Bool) -> Void = { _ in }

    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showCreateEvent = false
    /// Which night the open camera saves to.
    @State private var cameraRequest: CameraRequest?
    /// The sheet and the camera from appearing until their onDismiss has run, a moment after
    /// their binding clears. The hub hears the control is covered for all of it, so a sheet
    /// still on its way down is never torn down by the screen under it changing.
    @State private var unclosed: Set<HubCover> = []
    /// The control as last laid out, its caption included.
    @State private var height: CGFloat = HubPostControl.estimatedHeight

    /// Between the control and the home indicator.
    nonisolated static let bottomMargin: CGFloat = 12
    /// The control's height until it has been measured: the camera alone.
    nonisolated static let estimatedHeight: CGFloat = 60
    private static let cameraSize: CGFloat = 60

    private var isCovering: Bool {
        showCreateEvent || cameraRequest != nil
    }

    /// Covered, or the sheet or the camera is still closing.
    private var isHeld: Bool {
        isCovering || !unclosed.isEmpty
    }

    var body: some View {
        let state = HubPostControlState.for(nightRunning: appState.activeEvent != nil)
        let caption = captionText
        ZStack(alignment: .bottom) {
            // Always here, so the sheet and the camera hang off a view that stays while the
            // control hides.
            Color.clear
                .frame(height: 0)
            if isShown {
                control(state, caption: caption)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { measured in
                        height = measured
                    }
                    .padding(.bottom, Self.bottomMargin)
                    .transition(showTransition)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(showAnimation, value: isShown)
        .animation(swapAnimation, value: state)
        .animation(swapAnimation, value: caption)
        // "Posted · Undo" and the rest sit above the control, its caption included.
        .raisesToasts(by: height + Self.bottomMargin, active: isShown)
        .onChange(of: height, initial: true) { _, measured in
            room = measured + Self.bottomMargin
        }
        // Each counts from appearing until its onDismiss (`unclosed`).
        .sheet(isPresented: $showCreateEvent, onDismiss: { closed(.newNight) }) {
            CreateEventView(staysOnHub: true)
                .onAppear { opened(.newNight) }
        }
        .fullScreenCover(item: $cameraRequest, onDismiss: { closed(.camera) }) { request in
            Group {
                // Only the running night: one that has ended (from the watch, say) or been
                // deleted takes no more photos.
                if let event = appState.activeEvent, event.id == request.eventId {
                    NightCameraView(
                        event: event,
                        onCaptured: { back, front in
                            // Closes at once; the photo is saved and posted behind it.
                            cameraRequest = nil
                            NightPhotoCapture.post(back: back, front: front, event: event, appState: appState)
                        },
                        onClose: { cameraRequest = nil }
                    )
                    .environmentObject(appState)
                } else {
                    // The night is over or gone: nothing to take a photo for.
                    NightGoneCover()
                }
            }
            .onAppear { opened(.camera) }
        }
        .onChange(of: isHeld) { _, held in onCoveredChange(held) }
        // A close SwiftUI never reports mustn't hold the hub's screen for good: well past
        // any dismissal, let go.
        .task(id: isCovering) {
            guard !isCovering, !unclosed.isEmpty else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, !isCovering else { return }
            unclosed.removeAll()
        }
        // The camera closes with its night.
        .onChange(of: appState.activeEvent?.id) { _, id in
            if let request = cameraRequest, request.eventId != id { cameraRequest = nil }
        }
    }

    /// The camera, under its caption when there is one, or Start a night.
    @ViewBuilder
    private func control(_ state: HubPostControlState, caption: String?) -> some View {
        switch state {
        case .camera:
            VStack(spacing: 8) {
                if let caption {
                    captionPill(caption)
                        .transition(.opacity)
                }
                cameraButton
            }
            .padding(.horizontal, 16)
            .transition(swapTransition)
        case .startNight:
            startNightButton
                .padding(.horizontal, 16)
                .transition(swapTransition)
        }
    }

    /// A clean white disc with a black camera, on a soft shadow.
    private var cameraButton: some View {
        Button {
            openCamera()
        } label: {
            Image(systemName: "camera.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.black)
                .frame(width: Self.cameraSize, height: Self.cameraSize)
                .background(Color.white, in: Circle())
                .shadow(color: Color.black.opacity(0.35), radius: 12, x: 0, y: 4)
                .contentShape(Circle())
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel("Take a photo")
        .accessibilityHint(cameraHint)
        // Voice Control: "Tap Camera" as well as the full label.
        .accessibilityInputLabels(["Take a photo", "Camera"])
    }

    /// "Start a night to post" on dark frosted glass.
    private var startNightButton: some View {
        Button {
            openNewNight()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "moon.stars.fill")
                    .accessibilityHidden(true)
                Text("Start a night to post")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(minHeight: 48)
            .background { HubFrostedCapsule() }
            .contentShape(Capsule())
        }
        .buttonStyle(HubCardPressStyle())
    }

    /// Why the camera's photos stay on the phone: one line on the same glass, cut short at
    /// large text sizes rather than wrapping. Touches go through it to the feed.
    private func captionPill(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(Color.white.opacity(0.85))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background { HubFrostedCapsule() }
            .allowsHitTesting(false)
    }

    /// VoiceOver's hint on the camera.
    private var cameraHint: String {
        guard let night = appState.activeEvent else { return "" }
        return HubPostControlState.cameraHint(isIncognito: night.isIncognito,
                                              hasUsername: appState.postingIdentity.mayPost)
    }

    /// The caption over the camera, or nil when the photo posts.
    private var captionText: String? {
        guard let night = appState.activeEvent else { return nil }
        return HubPostControlState.caption(isIncognito: night.isIncognito,
                                           hasUsername: appState.postingIdentity.mayPost)
    }

    /// Opens the camera on the running night. Not while the new-night sheet is still on its
    /// way down: a cover presented then can be dropped.
    private func openCamera() {
        guard let night = appState.activeEvent, !isHeld else { return }
        Haptics.shared.play(.light)
        cameraRequest = CameraRequest(eventId: night.id)
    }

    private func openNewNight() {
        guard !isHeld else { return }
        showCreateEvent = true
    }

    private func opened(_ cover: HubCover) {
        unclosed.insert(cover)
    }

    /// The sheet or the camera has fully gone.
    private func closed(_ cover: HubCover) {
        unclosed.remove(cover)
    }

    /// Slides up from the bottom as it shows; a fade under Reduce Motion.
    private var showTransition: AnyTransition {
        reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .bottom).combined(with: .opacity)
    }

    private var showAnimation: Animation {
        reduceMotion ? Animation.easeInOut(duration: 0.2) : Animation.spring(response: 0.4, dampingFraction: 0.82)
    }

    /// Start a night becoming the camera once the night is on, and back once it ends.
    private var swapTransition: AnyTransition {
        reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.85).combined(with: .opacity)
    }

    private var swapAnimation: Animation {
        reduceMotion ? Animation.easeInOut(duration: 0.2) : Animation.spring(response: 0.35, dampingFraction: 0.8)
    }
}

/// The hub control's glass: dark frosted material with a dark tint, a faint 1 pt edge and
/// a soft shadow.
private struct HubFrostedCapsule: View {
    var body: some View {
        ZStack {
            Capsule().fill(.ultraThinMaterial)
            Capsule().fill(Color.black.opacity(0.35))
            Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        }
        .compositingGroup()
        .shadow(color: Color.black.opacity(0.45), radius: 16, x: 0, y: 6)
    }
}

/// The hub control's new-night sheet and camera.
private nonisolated enum HubCover: Hashable {
    case newNight, camera
}

/// The camera cover once its night is gone: black, with Close, and it closes itself once
/// the cover has finished coming up. Closing it from `onAppear`, mid-presentation, was
/// ignored and stranded a black screen with no way out.
private struct NightGoneCover: View {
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
/// Shared by the hub's floating control, the Live now row and the night camera.
struct HubCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}
