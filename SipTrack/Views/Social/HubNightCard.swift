import Combine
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

// MARK: - Night card

/// The card at the top of the Social hub. With no night on: start one. With a night
/// on: the camera, a line on how the night is going (tap it for the night screen),
/// and + Drink. An incognito night says its photos stay on the phone.
struct HubNightCard: View {
    /// Called once this card's + Drink sheet has closed after adding a drink (straight
    /// away or with "Drink anyway"), as the photo invitation opens. Drinks added anywhere
    /// else never call it.
    let onDrinkLogged: (DrinkType) -> Void
    /// True while one of this card's sheets or the camera is up or still closing, so the
    /// hub knows a pushed thread can't present over it directly, and doesn't swap the
    /// screen holding this card until its onDismiss has run.
    var onCoveredChange: (Bool) -> Void = { _ in }

    @EnvironmentObject var appState: AppState
    /// The photo invitation, kept above this card so it carries on in whichever night card
    /// is on screen (`HubInvitationStore`, from SocialRootView).
    @EnvironmentObject private var invitations: HubInvitationStore
    @ObservedObject private var notices = NoticeCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The camera button and the invitation morph into each other in this namespace.
    @Namespace private var morph

    @State private var showCreateEvent = false
    /// The night the + Drink sheet adds to.
    @State private var drinkSheetEvent: NightEvent?
    /// The + Drink sheet's presentation, new each time it is put up, so a drink left by an
    /// earlier sheet whose close was never reported can't carry into the next one.
    @State private var drinkSheetToken = UUID()
    /// Which night the open camera saves to.
    @State private var cameraRequest: CameraRequest?
    /// This card's sheets and the camera from appearing until their onDismiss has run, a
    /// moment after their binding clears. The hub hears the card is covered for all of it,
    /// so a sheet still on its way down (whose onDismiss hands its drink on) is never torn
    /// down by the screen under it changing.
    @State private var unclosed: Set<HubCover> = []
    /// The invitation on screen in place of the camera button: `invitations.prompt`, but
    /// only while no notice is up, so it never hides or races a safety warning (usually the
    /// "Heads up" for this very drink) and its countdown starts only once nothing is in
    /// front of it. Changed only by `syncInvitation`, inside one animation, so the feed
    /// below moves with the card.
    @State private var shownPrompt: PhotoPromptRequest?
    /// This card among the night cards `invitations` knows are on screen.
    @State private var cardID = UUID()

    private static let radius: CGFloat = 16
    private static let cameraSize: CGFloat = 62
    /// The live camera reads as a shutter, like the night camera's 72 pt white one: the
    /// gold disc, a small gap, then a thin white ring, 72 pt across.
    private static let shutterDisc: CGFloat = 60
    private static let shutterGap: CGFloat = 3
    private static let shutterRing: CGFloat = 3

    private var isCovering: Bool {
        showCreateEvent || drinkSheetEvent != nil || cameraRequest != nil
    }

    /// Covered, or a sheet or the camera is still closing.
    private var isHeld: Bool {
        isCovering || !unclosed.isEmpty
    }

    /// The invitation is up in this card, for the running night.
    private var showsInvitation: Bool {
        guard let prompt = shownPrompt, let event = appState.activeEvent else { return false }
        return prompt.eventId == event.id
    }

    /// No morph under Reduce Motion: the button and the invitation cross-fade.
    private var morphNamespace: Namespace.ID? {
        reduceMotion ? nil : morph
    }

    /// One spring for growing out of the camera button and folding back into it; a
    /// short fade under Reduce Motion.
    private var invitationAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.8)
    }

    var body: some View {
        let active = appState.activeEvent
        Group {
            if let event = active {
                live(event)
            } else {
                noNight
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .background(AppColors.surface, in: RoundedRectangle(cornerRadius: Self.radius))
        .overlay {
            ZStack {
                RoundedRectangle(cornerRadius: Self.radius)
                    .strokeBorder(AppColors.border, lineWidth: 1)
                // The invitation has no outline of its own: this card's border lights up
                // with it, fading in and out on the invitation's own timing (a colour
                // change alone under Reduce Motion).
                RoundedRectangle(cornerRadius: Self.radius)
                    .strokeBorder(AppColors.accent, lineWidth: 1)
                    .opacity(showsInvitation ? 0.7 : 0)
                    .animation(invitationAnimation, value: showsInvitation)
            }
            .allowsHitTesting(false)
        }
        .animation(.easeInOut(duration: 0.25), value: stateKey(active))
        // Each sheet and the camera counts from appearing until its onDismiss (`unclosed`).
        .sheet(isPresented: $showCreateEvent, onDismiss: { closed(.newNight) }) {
            CreateEventView(staysOnHub: true)
                .onAppear { opened(.newNight) }
        }
        .sheet(item: $drinkSheetEvent, onDismiss: { drinkSheetClosed() }) { event in
            HubDrinkSheet(event: event) { drink, entryId in
                invitations.drinkLogged(drink, eventId: event.id, entryId: entryId)
            }
            .onAppear { drinkSheetAppeared() }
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
        .onChange(of: isCovering) { _, covering in
            // The camera or another + Drink replaces the invitation; a new drink brings
            // a new one.
            if covering { closeInvitation() }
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
        .onChange(of: invitations.prompt?.id) { _, _ in syncInvitation() }
        .onChange(of: notices.current?.id) { _, _ in syncInvitation() }
        // The feed's capture bar asked for the camera or + Drink while this card is still
        // loaded; one scrolled out of the feed opens it on appearing instead.
        .onChange(of: invitations.pendingAction) { _, _ in performPendingAction() }
        // A photo can only go to a running night.
        .onChange(of: appState.activeEvent?.id) { _, id in
            invitations.nightChanged(to: id)
            // The camera closes with its night.
            if let request = cameraRequest, request.eventId != id { cameraRequest = nil }
        }
        // Social stays alive behind Nights; don't leave an old invitation waiting there.
        .onChange(of: appState.selectedTab) { _, tab in
            if tab != .social { closeInvitation() }
        }
        // An invitation handed over by the card this one replaced shows here, its
        // countdown starting now.
        .onAppear { cardAppeared() }
        // Scrolled away, or a pushed screen took over: the moment has passed, unless
        // another card takes over at once. Back on screen, it starts from the button.
        .onDisappear {
            invitations.cardDisappeared(cardID, runningNightId: appState.activeEvent?.id)
            shownPrompt = nil
        }
    }

    /// The + Drink sheet is up: the store learns which card's sheet the drink will come
    /// from. On appearing rather than on the tap, so a sheet still closing before it
    /// hands its own drink on first.
    private func drinkSheetAppeared() {
        opened(.drink)
        invitations.drinkSheetOpened(by: cardID, sheet: drinkSheetToken)
    }

    /// Puts the + Drink sheet up for `event`, as a presentation of its own.
    private func openDrinkSheet(_ event: NightEvent) {
        drinkSheetToken = UUID()
        drinkSheetEvent = event
    }

    /// Runs once the + Drink sheet is fully closed, so the invitation never lands on a
    /// closing sheet, and only then lets the hub change the screen under this card. No
    /// invitation if the night has ended.
    private func drinkSheetClosed() {
        let drink = invitations.drinkSheetClosed(by: cardID, runningNightId: appState.activeEvent?.id)
        closed(.drink)
        if let drink { onDrinkLogged(drink) }
    }

    private func opened(_ cover: HubCover) {
        unclosed.insert(cover)
    }

    /// A sheet or the camera has fully gone.
    private func closed(_ cover: HubCover) {
        unclosed.remove(cover)
    }

    // MARK: - Photo invitation

    private func cardAppeared() {
        invitations.cardAppeared(cardID)
        // Nothing left over for a night no longer running, or while Social is hidden.
        invitations.nightChanged(to: appState.activeEvent?.id)
        if appState.selectedTab != .social { closeInvitation() }
        syncInvitation()
        performPendingAction()
    }

    /// The feed's capture bar asked for the camera or + Drink and is scrolling back up to
    /// this card: opened here, the one place that presents them, once, and only for the
    /// running night while Social is on screen. Dropped if one of this card's own sheets is
    /// already up or still closing.
    private func performPendingAction() {
        guard invitations.pendingAction != nil else { return }
        let running = appState.activeEvent
        guard let action = invitations.takePendingAction(runningNightId: running?.id),
              let event = running, appState.selectedTab == .social, !isHeld else { return }
        switch action {
        case .camera:
            cameraRequest = CameraRequest(eventId: event.id)
        case .drink:
            openDrinkSheet(event)
        }
    }

    /// Puts the store's invitation on screen, or takes it off, once no notice is up.
    private func syncInvitation() {
        let next = notices.current == nil ? invitations.prompt : nil
        guard next?.id != shownPrompt?.id else { return }
        withAnimation(invitationAnimation) { shownPrompt = next }
        // Once per invitation, not each time it comes back after a notice or in the card
        // that took it over.
        if let next, invitations.shouldBuzz(next.id) {
            Haptics.shared.play(.light)
        }
    }

    private func closeInvitation() {
        invitations.close()
    }

    /// The camera button grown into the invitation: its disc becomes the invitation's
    /// camera, its area the invitation's faint background, while this card's border
    /// lights up; all of it folds back on Not now, Take photo, Undo or the timeout. Says
    /// where the photo goes from `event` as it is now, so an invitation carried over from
    /// before a username was picked, or across incognito being switched, never says the
    /// wrong thing.
    private func invitation(_ prompt: PhotoPromptRequest, event: NightEvent) -> some View {
        let copy = HubInvitationCopy.copy(drinkName: prompt.drinkName,
                                          isIncognito: event.isIncognito,
                                          hasUsername: appState.postingIdentity.mayPost)
        // The hub has no undo toast (that is the night screen's), so the invitation
        // carries it: the same undo, then the card folds back. None once the drink is
        // gone (taken back on the night screen or the watch).
        var undo: (() -> Void)? = nil
        if appState.entries.contains(where: { $0.id == prompt.entryId }) {
            undo = {
                appState.undoDrink(prompt.entryId)
                invitations.close(prompt.id)
            }
        }
        return PhotoPromptCard(
            title: copy.title,
            message: copy.message,
            morphNamespace: morphNamespace,
            onTakePhoto: {
                invitations.close()
                cameraRequest = CameraRequest(eventId: prompt.eventId)
            },
            // Only this card's own invitation: never one for a newer drink.
            onDismiss: {
                invitations.close(prompt.id)
            },
            onUndo: undo
        )
        // A newer drink is a new card, so its countdown starts over.
        .id(prompt.id)
        .transition(.opacity)
    }

    private func stateKey(_ event: NightEvent?) -> String {
        guard let event else { return "none" }
        return event.isIncognito ? "incognito-\(event.id)" : "live-\(event.id)"
    }

    // MARK: - No night

    private var noNight: some View {
        VStack(spacing: 0) {
            Image(systemName: "camera.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(AppColors.textSecondary)
                .frame(width: Self.cameraSize, height: Self.cameraSize)
                .background(Circle().fill(Color.white.opacity(0.06)))
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text("Start a night to post")
                    .font(.headline)
                    .foregroundStyle(AppColors.text)
                Text("Your photos go to friends while your night is on.")
                    .font(.footnote)
                    .foregroundStyle(AppColors.textSecondary)
            }
            .multilineTextAlignment(.center)
            .padding(.top, 12)
            .accessibilityElement(children: .combine)

            Button { showCreateEvent = true } label: {
                Text("Start night")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                    .frame(minHeight: 44)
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
            .padding(.top, 16)
        }
    }

    // MARK: - Live night

    private func live(_ event: NightEvent) -> some View {
        let bac = currentBAC(event.id)
        let limit = event.bacLimit ?? appState.userProfile.resolvedBACLimit
        let showsDrive = HubSafetyRows.showsDriveWarning(drivingMode: event.drivingMode, bac: bac, limit: limit)
        let showsCeiling = HubSafetyRows.showsCeiling(target: event.targetBAC, bac: bac)

        return VStack(spacing: 0) {
            // The night screen's safety lines, first: never behind the invitation.
            if showsDrive {
                driveRow(bac: bac, limit: limit)
                    .padding(.bottom, showsCeiling ? 8 : 16)
            }
            if showsCeiling {
                ceilingRow
                    .padding(.bottom, 16)
            }

            // After a drink from + Drink, the camera button grows into the photo
            // invitation right here.
            if let prompt = shownPrompt, prompt.eventId == event.id {
                invitation(prompt, event: event)
            } else {
                cameraButton(event)
                    .transition(.opacity)
            }

            statusLine(event, bac: bac)
                .padding(.top, 6)

            Button {
                Haptics.shared.play(.light)
                openDrinkSheet(event)
            } label: {
                Text("+ Drink")
                    .font(.headline)
                    .foregroundStyle(AppColors.accent)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .overlay {
                        Capsule().strokeBorder(AppColors.accent, lineWidth: 1.5)
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(HubCardPressStyle())
            .accessibilityLabel("Add a drink")
            // Voice Control: "Tap Drink" as well as the full label.
            .accessibilityInputLabels(["Drink", "Add a drink"])
            .padding(.top, 8)
        }
    }

    /// The big camera, drawn as a shutter. Its gold disc and its area are what grow into
    /// the photo invitation; the white ring fades.
    private func cameraButton(_ event: NightEvent) -> some View {
        // Incognito, or no username yet: the photo stays on the phone, and says why.
        let privateLine = PhotoPosting.privateLine(isIncognito: event.isIncognito,
                                                   hasUsername: appState.postingIdentity.mayPost)
        let staysPrivate = privateLine != nil
        return Button {
            Haptics.shared.play(.light)
            cameraRequest = CameraRequest(eventId: event.id)
        } label: {
            VStack(spacing: 10) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: Self.shutterDisc, height: Self.shutterDisc)
                    .background(AppColors.accent, in: Circle())
                    .photoPromptMorph(PhotoPromptCard.cameraMorphID, in: morphNamespace)
                    .padding(Self.shutterGap + Self.shutterRing)
                    .overlay {
                        Circle().strokeBorder(Color.white, lineWidth: Self.shutterRing)
                    }
                Text(privateLine ?? "Post a photo")
                    .font(.headline)
                    .foregroundStyle(AppColors.text)
                    .multilineTextAlignment(.center)
            }
            .contentShape(Rectangle())
            .photoPromptMorph(PhotoPromptCard.cardMorphID, in: morphNamespace)
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel(staysPrivate ? "Take photo" : "Post a photo")
        .accessibilityHint(PhotoPosting.spokenHint(isIncognito: event.isIncognito,
                                                   hasUsername: appState.postingIdentity.mayPost))
        // Voice Control: the private camera's visible text isn't its name, so give it
        // short ones to say.
        .accessibilityInputLabels(staysPrivate ? Self.incognitoCameraInputLabels : Self.cameraInputLabels)
    }

    private static let incognitoCameraInputLabels: [String] = ["Take photo", "Camera"]
    private static let cameraInputLabels: [String] = ["Post a photo", "Camera"]

    /// The night screen's "DO NOT DRIVE", compact: the car, "Don't drive", and about how
    /// long until the BAC is below the limit, by the same countdown.
    private func driveRow(bac: Double, limit: Double) -> some View {
        let countdown = HubSafetyRows.driveCountdown(
            bac: bac,
            limit: limit,
            beta: BACCalculator.eliminationRate(profile: appState.userProfile)
        )
        let title = HStack(spacing: 8) {
            Image(systemName: "car.fill")
            Text("Don't drive")
        }
        .font(.subheadline.weight(.bold))

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 8)
                if let countdown {
                    Text(countdown.compactText)
                        .monospacedDigit()
                }
            }
            // At large text sizes the time drops under the title.
            VStack(alignment: .leading, spacing: 4) {
                title
                if let countdown {
                    Text(countdown.compactText)
                        .monospacedDigit()
                }
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(AppColors.danger)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(AppColors.dangerDim, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(AppColors.danger.opacity(0.35), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HubSafetyRows.driveSpokenLabel(countdown))
    }

    /// The night screen's ceiling line, compact.
    private var ceilingRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "target")
                .foregroundStyle(AppColors.accent)
            Text("You've reached your ceiling")
                .foregroundStyle(AppColors.text)
            Spacer(minLength: 0)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(AppColors.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(AppColors.accent.opacity(0.3), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("You've reached your ceiling")
    }

    /// "Beer · drink 3 · 0.045%" with the BAC in its stage colour, then the live dot,
    /// how long the night has run and a chevron. Opens the night screen.
    private func statusLine(_ event: NightEvent, bac: Double) -> some View {
        let stamp = PhotoStamp.make(
            eventId: event.id,
            entries: appState.entries,
            drinkTypes: appState.allDrinkTypes,
            bac: bac,
            showBAC: true
        )
        let elapsed = appState.bacTick.timeIntervalSince(event.startTime)
        let stampLine = Text(Self.stampText(stamp, bac: bac))
            .font(.footnote)
            .monospacedDigit()
        // The time ends with a chevron, so the line shows it opens the night. Kept in the
        // time's unbreakable row, so it never wraps onto a line of its own.
        let running = HStack(spacing: 5) {
            LiveDot()
            Text(FriendNightFormat.duration(elapsed))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(AppColors.success)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppColors.textSecondary)
                .padding(.leading, 1)
                .accessibilityHidden(true)
        }
        .fixedSize()

        return Button { appState.pendingEventRoute = .event(event.id) } label: {
            // One line when it fits. Otherwise each part on a line of its own: the drink,
            // then the BAC, then the time, with no separator left at the start of a line.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    stampLine
                    running
                }
                VStack(spacing: 4) {
                    stackedStamp(stamp, bac: bac)
                    running
                }
            }
            .multilineTextAlignment(.center)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(HubCardPressStyle())
        // "Margarita, drink 3, BAC 0.061 percent, 1 hour 20 minutes".
        .accessibilityLabel("\(stamp.spokenText), \(Self.spokenDuration(elapsed))")
        .accessibilityHint("Opens your night")
    }

    /// The stamp on two lines: "Margarita · drink 3", then the BAC in its stage colour.
    @ViewBuilder
    private func stackedStamp(_ stamp: PhotoStamp, bac: Double) -> some View {
        let parts = stamp.parts
        Text(parts.name + parts.count)
            .font(.footnote)
            .foregroundStyle(AppColors.textSecondary)
        if let bacText = parts.bac {
            Text(bacText)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(IntoxicationStage.stage(for: bac).color)
        }
    }

    private func currentBAC(_ eventId: String) -> Double {
        _ = appState.bacTick
        return appState.currentBAC(for: eventId)
    }

    /// The stamp's text in the secondary colour, its BAC part in the stage colour.
    private static func stampText(_ stamp: PhotoStamp, bac: Double) -> AttributedString {
        let full = stamp.text
        let value = String(format: "%.3f%%", bac)
        guard stamp.bac != nil, full.hasSuffix(value) else {
            var plain = AttributedString(full)
            plain.foregroundColor = AppColors.textSecondary
            return plain
        }
        var result = AttributedString(String(full.dropLast(value.count)))
        result.foregroundColor = AppColors.textSecondary
        var bacPart = AttributedString(value)
        bacPart.foregroundColor = IntoxicationStage.stage(for: bac).color
        result += bacPart
        return result
    }

    /// "1 hour 20 minutes" for VoiceOver, which reads "1h 20m" letter by letter.
    private static func spokenDuration(_ interval: TimeInterval) -> String {
        let minutes = FriendNightFormat.wholeMinutes(interval)
        let h = minutes / 60
        let m = minutes % 60
        let mins = m == 1 ? "1 minute" : "\(m) minutes"
        guard h > 0 else { return mins }
        let hours = h == 1 ? "1 hour" : "\(h) hours"
        return "\(hours) \(mins)"
    }
}

/// The hub card's new-night sheet, + Drink sheet and camera.
private nonisolated enum HubCover: Hashable {
    case newNight, drink, camera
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

/// When the hub card shows the night screen's safety lines, and what they say. Same
/// rules as the night screen: "Don't drive" from the driving warning line, the ceiling
/// line once the BAC reaches the night's ceiling (`TargetBACBanner`).
enum HubSafetyRows {
    /// A driving night at or over the driving warning line, the line the pre-drink
    /// warning uses. `limit` is the night's (or the profile's) legal limit.
    static func showsDriveWarning(drivingMode: Bool, bac: Double, limit: Double) -> Bool {
        drivingMode && bac >= BACCalculator.drivingWarningThreshold(limit: limit)
    }

    /// The night screen's countdown to below the driving limit, or nil when there is
    /// nothing to count down: at the warning line but not over the limit, or under a
    /// minute to go. The row then says "Don't drive" alone.
    static func driveCountdown(bac: Double, limit: Double, beta: Double) -> DriveCountdown? {
        let countdown = DriveCountdown(
            bac: bac,
            bacLimit: BACCalculator.drivingThreshold(limit: limit),
            beta: beta
        )
        return countdown.isZero ? nil : countdown
    }

    /// "Don't drive, about 1 hour 20 minutes until below your limit".
    static func driveSpokenLabel(_ countdown: DriveCountdown?) -> String {
        guard let countdown else { return "Don't drive" }
        return "Don't drive, about \(countdown.spokenText) until below your limit"
    }

    /// The night has a ceiling and the BAC has reached it.
    static func showsCeiling(target: Double?, bac: Double) -> Bool {
        guard let target else { return false }
        return bac >= target
    }
}

/// A light press: dims and shrinks a touch, without the shrink under Reduce Motion.
/// Shared by the hub card and the photo invitation.
struct HubCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: - Capture bar requests

/// What the hub's floating capture bar asks the night card to open. The card stays the one
/// place that presents its camera and + Drink sheet.
nonisolated enum HubCardAction: Equatable {
    case camera, drink
}

/// A capture-bar tap waiting for the night card to come back on screen: what to open, for
/// which night, and when it was asked for.
nonisolated struct HubCardRequest: Equatable {
    /// Plenty for the feed to scroll back up to the card. Older than this, the request is no
    /// longer what the tap meant, and opens nothing.
    static let lifetime: TimeInterval = 3

    let action: HubCardAction
    let eventId: String
    let requestedAt: Date

    func isFresh(at now: Date) -> Bool {
        now.timeIntervalSince(requestedAt) <= Self.lifetime
    }
}

// MARK: - Invitation handover

/// What the hub's invitation says, worked out each time it is drawn from the night and the
/// username as they are then, never frozen when the drink was added: a username picked
/// since, or incognito switched, changes where the photo goes.
nonisolated enum HubInvitationCopy {
    static func copy(drinkName: String, isIncognito: Bool, hasUsername: Bool) -> (title: String, message: String) {
        let posts = PhotoPosting.posts(isIncognito: isIncognito, hasUsername: hasUsername)
        return PhotoPrompt.copy(drinkName: drinkName, incognito: !posts)
    }
}

/// The hub's photo invitation, kept above the night cards rather than in one of them.
/// Social shows one card on the connecting and choose-username screens and another in the
/// feed, and the profile landing swaps one for the other. Kept here, a drink waiting for
/// its + Drink sheet to close, or an invitation already up, carries on in whichever card is
/// on screen. `Drink` is the drink handed back once its sheet has closed (`DrinkType`).
nonisolated struct HubInvitationState<Drink> {
    /// A drink just added from + Drink, and what its invitation needs.
    nonisolated struct LoggedDrink {
        let drink: Drink
        let name: String
        let eventId: String
        let entryId: String
    }

    /// The drink waiting for its sheet to have fully closed.
    private(set) var pending: LoggedDrink?
    /// The card whose + Drink sheet is up or still closing.
    private(set) var drinkSheetCard: UUID?
    /// That sheet: a new id each time a card presents one.
    private(set) var drinkSheet: UUID?
    /// The open invitation, whichever card shows it.
    private(set) var prompt: PhotoPromptRequest?
    /// The last invitation that buzzed, so a card taking it over doesn't buzz again.
    private(set) var buzzedID: UUID?
    /// The night cards on screen.
    private(set) var cardsOnScreen: Set<UUID> = []
    /// What the hub's capture bar asked the night card to open, until a card opens it.
    private(set) var pendingAction: HubCardRequest?

    init() {}

    /// `card`'s + Drink sheet `sheet` is up, `sheet` being new for each presentation. A newer
    /// drink is coming, so the invitation goes, and a drink left by a sheet that never
    /// reported closing, one of this same card's included, is dropped so it can't bring one
    /// up later. Nothing changes for the sheet already up appearing again.
    mutating func drinkSheetOpened(by card: UUID, sheet: UUID) {
        guard drinkSheet != sheet else { return }
        pending = nil
        prompt = nil
        drinkSheetCard = card
        drinkSheet = sheet
    }

    /// The open sheet added a drink. A second one before it closes replaces the first.
    mutating func drinkLogged(_ drink: Drink, name: String, eventId: String, entryId: String) {
        pending = LoggedDrink(drink: drink, name: name, eventId: eventId, entryId: entryId)
    }

    /// `card`'s + Drink sheet has fully closed: the drink waiting becomes the invitation,
    /// if its night is still the running one. Where its photo would go is left to the card
    /// showing it (`HubInvitationCopy`). Returns the drink handed on, if any.
    @discardableResult
    mutating func drinkSheetClosed(by card: UUID, runningNightId: String?) -> LoggedDrink? {
        // A late close from a card that has gone can't take a newer sheet's drink.
        guard drinkSheetCard == card else { return nil }
        drinkSheetCard = nil
        drinkSheet = nil
        guard let logged = pending else { return nil }
        pending = nil
        guard logged.eventId == runningNightId else { return nil }
        prompt = PhotoPromptRequest(
            drinkName: logged.name,
            eventId: logged.eventId,
            entryId: logged.entryId
        )
        return logged
    }

    mutating func cardAppeared(_ card: UUID) {
        cardsOnScreen.insert(card)
    }

    /// `card` left the screen. A drink its + Drink sheet added goes on as if the sheet had
    /// closed, since the sheet went with the card.
    mutating func cardDisappeared(_ card: UUID, runningNightId: String?) {
        cardsOnScreen.remove(card)
        if drinkSheetCard == card, pending != nil {
            drinkSheetClosed(by: card, runningNightId: runningNightId)
        }
    }

    /// A moment after a card leaves. With no card back on screen (scrolled away, a screen
    /// pushed over it) the moment has passed; a card taking over keeps the invitation.
    mutating func closeIfNoCard() {
        if cardsOnScreen.isEmpty { prompt = nil }
    }

    /// Takes the invitation down. With `id`, only if it is still that one, never one for a
    /// newer drink.
    mutating func close(_ id: UUID? = nil) {
        guard let open = prompt else { return }
        if let id, open.id != id { return }
        prompt = nil
    }

    /// A photo can only go to the running night: an invitation, or a capture-bar request,
    /// for any other goes.
    mutating func nightChanged(to runningNightId: String?) {
        if let open = prompt, open.eventId != runningNightId { prompt = nil }
        if let request = pendingAction, request.eventId != runningNightId { pendingAction = nil }
    }

    /// The hub's capture bar asked for the camera or + Drink on `eventId`, the running night.
    /// A newer tap replaces one still waiting.
    mutating func requestAction(_ action: HubCardAction, eventId: String, now: Date) {
        pendingAction = HubCardRequest(action: action, eventId: eventId, requestedAt: now)
    }

    /// The night card takes the waiting request, once: the next call finds nothing. Nothing
    /// to open for a night no longer running, or for a request too old to still be what the
    /// tap meant (`HubCardRequest.lifetime`).
    mutating func takePendingAction(runningNightId: String?, now: Date) -> HubCardAction? {
        guard let request = pendingAction else { return nil }
        pendingAction = nil
        guard request.eventId == runningNightId, request.isFresh(at: now) else { return nil }
        return request.action
    }

    /// Social was left before the night card opened what the bar asked for.
    mutating func cancelPendingAction() {
        pendingAction = nil
    }

    /// True the first time an invitation comes on screen, however many cards or notices it
    /// passes through after.
    mutating func shouldBuzz(_ id: UUID) -> Bool {
        guard buzzedID != id else { return false }
        buzzedID = id
        return true
    }
}

/// `HubInvitationState` for every night card in Social. Owned by SocialRootView, so it
/// outlives any one card. Only the invitation and the capture bar's request are published;
/// the rest changes without redrawing anything.
final class HubInvitationStore: ObservableObject {
    /// The open invitation, for whichever card is on screen.
    @Published private(set) var prompt: PhotoPromptRequest?
    /// What the capture bar asked the night card to open, until a card opens it.
    @Published private(set) var pendingAction: HubCardRequest?

    private var state = HubInvitationState<DrinkType>()
    /// A moment after a card leaves, checks whether another took over.
    private var takeoverCheck: Task<Void, Never>?

    func drinkSheetOpened(by card: UUID, sheet: UUID) {
        update { $0.drinkSheetOpened(by: card, sheet: sheet) }
    }

    func drinkLogged(_ drink: DrinkType, eventId: String, entryId: String) {
        let name = drink.name
        update { $0.drinkLogged(drink, name: name, eventId: eventId, entryId: entryId) }
    }

    /// `card`'s + Drink sheet has fully closed. Returns the drink whose invitation opened.
    func drinkSheetClosed(by card: UUID, runningNightId: String?) -> DrinkType? {
        let logged = update { $0.drinkSheetClosed(by: card, runningNightId: runningNightId) }
        return logged?.drink
    }

    func cardAppeared(_ card: UUID) {
        update { $0.cardAppeared(card) }
    }

    /// `card` left the screen. Unless another card is on screen a moment later (the feed's
    /// replacing the connecting screen's), the invitation goes.
    func cardDisappeared(_ card: UUID, runningNightId: String?) {
        update { $0.cardDisappeared(card, runningNightId: runningNightId) }
        takeoverCheck?.cancel()
        takeoverCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.update { $0.closeIfNoCard() }
        }
    }

    func close(_ id: UUID? = nil) {
        update { $0.close(id) }
    }

    func nightChanged(to runningNightId: String?) {
        update { $0.nightChanged(to: runningNightId) }
    }

    func shouldBuzz(_ id: UUID) -> Bool {
        update { $0.shouldBuzz(id) }
    }

    /// The capture bar's camera or + Drink, for the night card to open as the feed scrolls
    /// back up to it.
    func requestAction(_ action: HubCardAction, eventId: String) {
        let now = Date()
        update { $0.requestAction(action, eventId: eventId, now: now) }
    }

    /// What the night card should open now, taken once; nil when there is nothing, or it no
    /// longer applies.
    func takePendingAction(runningNightId: String?) -> HubCardAction? {
        let now = Date()
        return update { $0.takePendingAction(runningNightId: runningNightId, now: now) }
    }

    func cancelPendingAction() {
        update { $0.cancelPendingAction() }
    }

    /// Changes the state, then publishes the invitation and the capture bar's request if
    /// they changed.
    @discardableResult
    private func update<T>(_ change: (inout HubInvitationState<DrinkType>) -> T) -> T {
        let result = change(&state)
        if state.prompt?.id != prompt?.id { prompt = state.prompt }
        if state.pendingAction != pendingAction { pendingAction = state.pendingAction }
        return result
    }
}
