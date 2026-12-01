import SwiftUI

// MARK: - Post control

/// Which control floats at the bottom of the Social hub, and what it says about where a
/// photo goes.
nonisolated enum HubPostControlState: Equatable {
    /// A night is running, incognito included: the dock, with the night and the camera.
    case camera
    /// No night: "Start a night".
    case startNight

    static func `for`(nightRunning: Bool) -> HubPostControlState {
        nightRunning ? .camera : .startNight
    }

    /// VoiceOver's hint on the camera: "Photos stay on your phone" on an incognito night or
    /// without a username, where nothing posts; empty when the photo posts.
    static func cameraHint(isIncognito: Bool, hasUsername: Bool) -> String {
        PhotoPosting.posts(isIncognito: isIncognito, hasUsername: hasUsername) ? "" : "Photos stay on your phone"
    }

    /// The caption over the dock when its photos stay on the phone, saying why (the night
    /// camera's own line); nil when they post.
    static func caption(isIncognito: Bool, hasUsername: Bool) -> String? {
        PhotoPosting.privateLine(isIncognito: isIncognito, hasUsername: hasUsername)
    }

    /// The dock's name for the running night.
    static func nightTitle(isIncognito: Bool) -> String {
        isIncognito ? "Incognito night" : "Your night"
    }

    /// How long the night has run, as the dock shows it: "35m", "1h 35m". A start still
    /// ahead (the phone's clock moved back) reads "0m".
    static func elapsedText(since start: Date, now: Date) -> String {
        FriendNightFormat.duration(now.timeIntervalSince(start))
    }

    /// The same for VoiceOver, which reads "1h 35m" letter by letter: "1 hour 35 minutes",
    /// "35 minutes", "2 hours".
    static func spokenElapsed(since start: Date, now: Date) -> String {
        let total = FriendNightFormat.wholeMinutes(now.timeIntervalSince(start))
        let hours = total / 60
        let minutes = total % 60
        let mins = minutes == 1 ? "1 minute" : "\(minutes) minutes"
        guard hours > 0 else { return mins }
        let hrs = hours == 1 ? "1 hour" : "\(hours) hours"
        return minutes == 0 ? hrs : "\(hrs) \(mins)"
    }

    /// VoiceOver's label on the dock's night: "Your night, 1 hour 35 minutes".
    static func nightLabel(isIncognito: Bool, since start: Date, now: Date) -> String {
        "\(nightTitle(isIncognito: isIncognito)), \(spokenElapsed(since: start, now: now))"
    }

    /// Between the dock and the bottom of the safe area: just clear of a home indicator,
    /// whose own room under it already lifts the dock off the edge; 12 pt on a phone with a
    /// Home button, where the safe area ends at the edge of the screen.
    static func bottomMargin(overHomeIndicator: Bool) -> CGFloat {
        overHomeIndicator ? 4 : 12
    }
}

/// The dock floating at the bottom centre of the Social hub, whatever the scroll. With a
/// night running (incognito too): one pill of glass holding the night (a live dot, "Your
/// night" and how long it has run, opening the night screen) and a round white camera that
/// opens the night camera, with a small caption over it when its photos stay on the phone.
/// With none: "Start a night", which opens the new-night sheet and turns into the dock once
/// the night has started. A soft fade behind it lets the photos pass under it calmly. It
/// presents the sheet and the camera itself, from a view that stays while the dock hides,
/// so hiding it never takes them down. Toasts sit above it while it shows.
struct HubPostControl: View {
    /// Social is on screen with nothing of the hub's own over it, so the dock shows. Its own
    /// sheet and camera don't hide it: it is still there, toasts above it, as they close.
    let isShown: Bool
    /// The room the dock takes along the bottom, its margin included, for the space kept
    /// under the scroll above it. The last height measured stays while it is hidden.
    @Binding var room: CGFloat
    /// True while the new-night sheet or the camera is up or still closing, so the hub knows
    /// a pushed thread can't present over it directly, and doesn't swap the screen holding
    /// this dock until its onDismiss has run.
    var onCoveredChange: (Bool) -> Void = { _ in }

    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showCreateEvent = false
    /// Which night the open camera saves to.
    @State private var cameraRequest: CameraRequest?
    /// The sheet and the camera from appearing until their onDismiss has run, a moment after
    /// their binding clears. The hub hears the dock is covered for all of it, so a sheet
    /// still on its way down is never torn down by the screen under it changing.
    @State private var unclosed: Set<HubCover> = []
    /// The dock as last laid out, its caption included.
    @State private var height: CGFloat = HubPostControl.estimatedHeight
    /// Between the dock and the bottom of the safe area (`HubPostControlState.bottomMargin`).
    @State private var margin: CGFloat = HubPostControl.bottomMargin

    /// Between the dock and the bottom of the safe area until the screen has been measured:
    /// the margin over a Home button.
    nonisolated static let bottomMargin: CGFloat = 12
    /// The dock's height until it has been measured: 48 pt buttons in 6 pt of glass.
    nonisolated static let estimatedHeight: CGFloat = 60
    /// The fade behind the dock, above the safe area; with a home indicator's 34 pt under it,
    /// 150 pt in all.
    private static let fadeHeight: CGFloat = 116
    /// The night's segment and the camera.
    private static let buttonSize: CGFloat = 48
    /// The glass around them, and between them.
    private static let dockPadding: CGFloat = 6

    private var isCovering: Bool {
        showCreateEvent || cameraRequest != nil
    }

    /// Covered, or the sheet or the camera is still closing.
    private var isHeld: Bool {
        isCovering || !unclosed.isEmpty
    }

    var body: some View {
        let night = appState.activeEvent
        let state = HubPostControlState.for(nightRunning: night != nil)
        let caption = captionText
        ZStack(alignment: .bottom) {
            // Always here, so the sheet and the camera hang off a view that stays while the
            // dock hides. It also finds out whether a home indicator is under the dock.
            Color.clear
                .frame(height: 0)
                .background { homeIndicatorProbe }
            if isShown {
                fade
                    .transition(.opacity)
                control(state, night: night, caption: caption)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { measured in
                        height = measured
                    }
                    .padding(.bottom, margin)
                    .transition(showTransition)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(showAnimation, value: isShown)
        .animation(swapAnimation, value: state)
        .animation(swapAnimation, value: caption)
        // "Posted · Undo" and the rest sit above the dock, its caption included.
        .raisesToasts(by: height + margin, active: isShown)
        .onChange(of: height + margin, initial: true) { _, total in
            room = total
        }
        // Each counts from appearing until its onDismiss (`unclosed`).
        .sheet(isPresented: $showCreateEvent, onDismiss: { closed(.newNight) }) {
            // Started here, the night opens on Nights like anywhere else.
            CreateEventView()
                .onAppear { opened(.newNight) }
        }
        .fullScreenCover(item: $cameraRequest, onDismiss: { closed(.camera) }) { request in
            Group {
                // Only the running night: one that has ended (from the watch, say) or been
                // deleted takes no more photos.
                if let event = appState.activeEvent, event.id == request.eventId {
                    NightCameraView(
                        event: event,
                        onCaptured: { main, inset in
                            // Closes at once; the photo is saved and posted behind it.
                            cameraRequest = nil
                            NightPhotoCapture.post(main: main, inset: inset, event: event, appState: appState)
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

    /// The dock, under its caption when there is one, or Start a night.
    @ViewBuilder
    private func control(_ state: HubPostControlState, night: NightEvent?,
                         caption: String?) -> some View {
        switch state {
        case .camera:
            if let night {
                VStack(spacing: 8) {
                    if let caption {
                        captionPill(caption)
                            .transition(.opacity)
                    }
                    nightDock(night)
                }
                .padding(.horizontal, 16)
                .transition(swapTransition)
            }
        case .startNight:
            startNightButton
                .padding(.horizontal, 16)
                .transition(swapTransition)
        }
    }

    /// The running night and the camera on one pill of glass.
    private func nightDock(_ night: NightEvent) -> some View {
        HStack(spacing: Self.dockPadding) {
            nightButton(night)
            cameraButton
                .overlay {
                    if nudgesPhoto(on: night) {
                        PhotoNudgeRing(pulses: !reduceMotion)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.3), value: nudgesPhoto(on: night))
        }
        .padding(Self.dockPadding)
        .background { HubFrostedCapsule() }
    }

    /// "● Your night 1h 35m ›", its time moving on each minute of the night, opening the
    /// night screen. Each update lands a second past the minute, so the whole minutes counted
    /// from it never come up one short by a rounding error.
    private func nightButton(_ night: NightEvent) -> some View {
        TimelineView(.periodic(from: night.startTime.addingTimeInterval(1), by: 60)) { context in
            Button {
                openNight(night)
            } label: {
                nightLabel(night, now: context.date)
            }
            .buttonStyle(HubCardPressStyle())
            .accessibilityLabel(HubPostControlState.nightLabel(isIncognito: night.isIncognito,
                                                               since: night.startTime,
                                                               now: context.date))
            .accessibilityHint("Opens your night")
        }
    }

    private func nightLabel(_ night: NightEvent, now: Date) -> some View {
        HStack(spacing: 9) {
            liveDot(incognito: night.isIncognito)
            Text(HubPostControlState.nightTitle(isIncognito: night.isIncognito))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppColors.text)
            Text(HubPostControlState.elapsedText(since: night.startTime, now: now))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(AppColors.textSecondary)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .imageScale(.small)
                .foregroundStyle(AppColors.textSecondary)
        }
        // One line, a little smaller at the largest sizes rather than wrapping.
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .frame(minHeight: Self.buttonSize)
        .contentShape(Capsule())
    }

    /// A still 7 pt dot in a soft 4 pt halo: green, or grey on an incognito night.
    private func liveDot(incognito: Bool) -> some View {
        let tint = incognito ? AppColors.textSecondary : HubDockStyle.live
        return Circle()
            .fill(tint)
            .frame(width: 7, height: 7)
            .background {
                Circle()
                    .fill(tint.opacity(0.18))
                    .frame(width: 15, height: 15)
            }
    }

    /// A gold ring round the camera for a while after a drink (`PhotoNudge`), where the
    /// photo would post.
    private func nudgesPhoto(on night: NightEvent) -> Bool {
        guard let nudge = appState.photoNudge else { return false }
        return nudge.shows(on: night.id, at: Date()) && !night.isIncognito && appState.postingIdentity.mayPost
    }

    /// A clean white disc with a black camera.
    private var cameraButton: some View {
        Button {
            openCamera()
        } label: {
            Image(systemName: "camera")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.black)
                .frame(width: Self.buttonSize, height: Self.buttonSize)
                .background(Color.white, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel("Take a photo")
        .accessibilityHint(cameraHint)
        // Voice Control: "Tap Camera" as well as the full label.
        .accessibilityInputLabels(["Take a photo", "Camera"])
    }

    /// A gold moon and "Start a night" on the dock's glass.
    private var startNightButton: some View {
        Button {
            openNewNight()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "moon")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppColors.accent)
                    .accessibilityHidden(true)
                Text("Start a night")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppColors.text)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.leading, 18)
            .padding(.trailing, 22)
            .frame(minHeight: 52)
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

    /// From the bottom of the screen up behind the dock: clear, then the background at 85%
    /// by 70% of the way down, then the background itself, so the photos pass under the dock
    /// calmly. Touches go through it.
    private var fade: some View {
        LinearGradient(
            stops: [
                Gradient.Stop(color: AppColors.background.opacity(0), location: 0),
                Gradient.Stop(color: AppColors.background.opacity(0.85), location: 0.7),
                Gradient.Stop(color: AppColors.background, location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: Self.fadeHeight)
        .frame(maxWidth: .infinity)
        .ignoresSafeArea(.container, edges: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Reaches down into the safe area under the dock: any room there is a home indicator's.
    private var homeIndicatorProbe: some View {
        Color.clear
            .ignoresSafeArea(.container, edges: .bottom)
            .onGeometryChange(for: Bool.self, of: { $0.safeAreaInsets.bottom > 0 }) { overIndicator in
                margin = HubPostControlState.bottomMargin(overHomeIndicator: overIndicator)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// VoiceOver's hint on the camera.
    private var cameraHint: String {
        guard let night = appState.activeEvent else { return "" }
        return HubPostControlState.cameraHint(isIncognito: night.isIncognito,
                                              hasUsername: appState.postingIdentity.mayPost)
    }

    /// The caption over the dock, or nil when the photo posts.
    private var captionText: String? {
        guard let night = appState.activeEvent else { return nil }
        return HubPostControlState.caption(isIncognito: night.isIncognito,
                                           hasUsername: appState.postingIdentity.mayPost)
    }

    /// The night screen, the way the rest of the app opens it: Nights, with just the night.
    private func openNight(_ night: NightEvent) {
        guard !isHeld else { return }
        appState.pendingEventRoute = .event(night.id)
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

    /// Start a night becoming the dock once the night is on, and back once it ends.
    private var swapTransition: AnyTransition {
        reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.85).combined(with: .opacity)
    }

    private var swapAnimation: Animation {
        reduceMotion ? Animation.easeInOut(duration: 0.2) : Animation.spring(response: 0.35, dampingFraction: 0.8)
    }
}

/// The dock's colours, from the approved mock.
private enum HubDockStyle {
    /// rgba(28, 28, 38, 0.82): the glass's tint over the blur.
    static let glass = Color(red: 28 / 255, green: 28 / 255, blue: 38 / 255).opacity(0.82)
    /// The live dot's green.
    static let live = Color(hex: "#30D158")
}

/// The dock's glass: a blur under a dark tint, a faint 1 pt edge and a soft shadow.
private struct HubFrostedCapsule: View {
    var body: some View {
        ZStack {
            Capsule().fill(.ultraThinMaterial)
            Capsule().fill(HubDockStyle.glass)
            Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        }
        .compositingGroup()
        .shadow(color: Color.black.opacity(0.45), radius: 15, x: 0, y: 10)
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
/// Shared by the hub's dock, the Live now row and the night camera.
struct HubCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Round the dock's camera for a while after a drink: a gold ring with a soft ring
/// breathing out of it, or the ring alone under Reduce Motion. Drawn in the dock's own
/// padding, and never in the way of a tap.
private struct PhotoNudgeRing: View {
    let pulses: Bool
    @State private var pulsing = false

    var body: some View {
        ZStack {
            if pulses {
                Circle()
                    .stroke(AppColors.accent.opacity(0.55), lineWidth: 2)
                    .scaleEffect(pulsing ? 1.3 : 1)
                    .opacity(pulsing ? 0 : 1)
            }
            Circle()
                .strokeBorder(AppColors.accent, lineWidth: 2)
        }
        .frame(width: 56, height: 56)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard pulses else { return }
            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { pulsing = true }
        }
    }
}
