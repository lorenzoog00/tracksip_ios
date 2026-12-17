import AVFoundation
import Combine
import SwiftUI
import UIKit

/// Where camera permission stands, as the night camera needs it.
nonisolated enum CameraAccess: Equatable {
    /// No camera at all, like the Simulator.
    case noCamera
    case notDetermined
    /// Denied or restricted: only Settings can change it.
    case denied
    case authorized

    static var current: CameraAccess {
        guard DualCameraController.hasCamera else { return .noCamera }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .authorized
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }
}

/// Whether a night's photos post, and what the camera says when they don't. Nothing posts
/// from an incognito night, and nothing posts without a username: the server has no shared
/// night to post to, so a shot then is kept on the phone exactly like an incognito one.
/// `hasUsername` is false only when my profile is known to have none
/// (`PostingIdentity.mayPost`): before it has loaded, photos post and the camera reads as
/// usual.
nonisolated enum PhotoPosting {
    static let incognitoLine = "Incognito · photos stay on your phone"
    static let noUsernameLine = "Pick a username to post · photos stay on your phone"

    static func posts(isIncognito: Bool, hasUsername: Bool) -> Bool {
        !isIncognito && hasUsername
    }

    /// The line under the camera's stamp (and on the hub's camera) when a shot stays on the
    /// phone; nil when it posts.
    static func privateLine(isIncognito: Bool, hasUsername: Bool) -> String? {
        if isIncognito { return incognitoLine }
        if !hasUsername { return noUsernameLine }
        return nil
    }

    /// The same for VoiceOver, as a hint; empty when the photo posts.
    static func spokenHint(isIncognito: Bool, hasUsername: Bool) -> String {
        if isIncognito { return "Incognito. Photos stay on your phone." }
        if !hasUsername { return "Pick a username to post. Photos stay on your phone." }
        return ""
    }
}

/// The one-time "Your night photos now post to your friends" notice stands between the
/// first posting shot and the shutter: no photo can post before it is answered.
nonisolated enum PhotoNoticeGate {
    /// Owed on a night that posts (not incognito, and with a username) until "Got it".
    static func mustShow(isIncognito: Bool, hasUsername: Bool, seen: Bool) -> Bool {
        PhotoPosting.posts(isIncognito: isIncognito, hasUsername: hasUsername) && !seen
    }

    /// The shutter works once the camera is ready and no notice is owed.
    static func shutterEnabled(cameraReady: Bool, isIncognito: Bool, hasUsername: Bool, seen: Bool) -> Bool {
        cameraReady && !mustShow(isIncognito: isIncognito, hasUsername: hasUsername, seen: seen)
    }
}

/// How many night cameras are on screen, from any of the three ways in (the hub, the night
/// screen, the lock-screen button), so the lock-screen button never opens a second camera
/// over one already up: two capture sessions at once fail or keep pausing each other.
enum NightCameraPresence {
    private static var onScreen: Set<UUID> = []
    /// Run once the last camera has gone (`whenGone`).
    private static var waiting: [() -> Void] = []

    static var isShowing: Bool { !onScreen.isEmpty }

    static func appeared(_ id: UUID) {
        onScreen.insert(id)
    }

    static func disappeared(_ id: UUID) {
        onScreen.remove(id)
        guard onScreen.isEmpty, !waiting.isEmpty else { return }
        let due = waiting
        waiting = []
        due.forEach { $0() }
    }

    /// `action` now with no night camera up, or once the last one has gone: "Posted · Undo"
    /// never comes up over the camera, where it would draw without its Undo and gain it as
    /// the camera left.
    static func whenGone(_ action: @escaping () -> Void) {
        if onScreen.isEmpty {
            action()
        } else {
            waiting.append(action)
        }
    }
}

/// The night camera, BeReal-style: one press takes the back and front cameras together.
/// The back camera fills a 3:4 frame rounded like a post, the front sits top-left as a
/// small inset with a white edge (tap it, or Swap, to make it the big one), and the stamp
/// shows above the shutter exactly as friends will see it. Whichever camera is big when
/// the shutter fires is the big photo of the post. After the shutter the photo shows as it
/// will post (`PostPreviewScreen`): "Post" sends it and follows it until it is out, then the
/// camera closes; ✕ drops it and goes back to the camera. Nothing is saved or queued
/// before Post.
struct NightCameraView: View {
    let event: NightEvent
    let onClose: () -> Void

    @EnvironmentObject var appState: AppState
    @StateObject private var camera = DualCameraController()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var access = CameraAccess.current
    /// The white flash over the screen as a photo is taken.
    @State private var flashOpacity = 0.0
    /// The stamp line and the shutter row together: the height a toast clears.
    @State private var controlsHeight: CGFloat = 0
    /// This camera in `NightCameraPresence`.
    @State private var presenceID = UUID()
    /// The shot on the preview, until Post or ✕.
    @State private var shot: TakenShot?
    /// Its Post button, once tapped.
    @StateObject private var posting = PostProgress()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let shot {
                PostPreviewScreen(
                    shot: shot,
                    phase: posting.phase,
                    keepsOnPhone: NightPhotoCapture.keepsOnPhone(liveNight, appState: appState),
                    privateLine: PhotoPosting.privateLine(isIncognito: liveNight.isIncognito,
                                                          hasUsername: appState.postingIdentity.mayPost),
                    onPost: { post(shot) },
                    onDiscard: { discard() },
                    onClose: {
                        posting.closing()
                        close()
                    }
                )
                .transition(.opacity)
            } else {
                content
                // Drawn in the camera itself, not presented: a sheet can fail to come up when
                // UIKit hosts the camera (the lock-screen button), and the shutter stays off
                // until "Got it" either way.
                if noticeOwed {
                    postingNotice
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: shot?.id)
        .animation(.easeOut(duration: 0.2), value: noticeOwed)
        .overlay {
            Color.white
                .opacity(flashOpacity)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .statusBarHidden(true)
        .onAppear {
            NightCameraPresence.appeared(presenceID)
            // Upright whatever came before (a chart left free to turn, say).
            AppOrientation.allow(.portrait, in: PresentationAnchor.root()?.view.window?.windowScene)
            access = CameraAccess.current
            if access == .authorized { camera.start() }
            // The post comes a moment later: wake the server now.
            NightPhotoCapture.warmUp(liveNight, appState: appState)
        }
        .onChange(of: posting.phase) { _, phase in
            PostTrace.log("preview", "\(phase)")
            switch phase {
            case .posted:
                closeSoon(after: PostProgress.closeAfterPosted)
            case .saved:
                closeSoon(after: PostProgress.closeAfterSaved)
            case .done:
                close()
            case .ready, .posting, .slow, .rejected:
                break
            }
        }
        .onDisappear {
            NightCameraPresence.disappeared(presenceID)
            camera.stop()
        }
        .onChange(of: access) { _, now in
            if now == .authorized { camera.start() }
        }
        // A photo can only go to a running night: ended from the watch or another phone
        // (or deleted), the camera closes, whichever way it was opened.
        .onChange(of: appState.activeEvent?.id) { _, activeId in
            if activeId != event.id { close() }
        }
        // Notifications rather than the scene phase, so this also works when UIKit hosts
        // the camera (the lock-screen button).
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            camera.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            access = CameraAccess.current
            // Not under the preview: the camera rests until ✕.
            if access == .authorized, shot == nil { camera.start() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch access {
        case .authorized:
            if camera.status == .unavailable {
                placeholder("The camera couldn't start", detail: "Close it and try again.")
            } else {
                cameraScreen
            }
        case .notDetermined:
            permission(denied: false)
        case .denied:
            permission(denied: true)
        case .noCamera:
            placeholder("No camera on this device", detail: nil)
        }
    }

    // MARK: - First-post notice

    /// The night as it is now: it may turn incognito (or back) while the camera is up.
    private var liveNight: NightEvent {
        appState.events.first { $0.id == event.id } ?? event
    }

    /// The one-time "photos now post" notice is owed: up over the camera, shutter off.
    private var noticeOwed: Bool {
        PhotoNoticeGate.mustShow(isIncognito: liveNight.isIncognito,
                                 hasUsername: appState.postingIdentity.mayPost,
                                 seen: appState.userProfile.photoPostsNoticeSeen)
    }

    /// Stops the camera, dropping a shot still being taken (or one on the preview, never
    /// posted), then closes. A shot already sent goes on posting from the queue.
    private func close() {
        camera.stop()
        onClose()
    }

    private func closeSoon(after delay: Duration) {
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            close()
        }
    }

    // MARK: - Preview

    /// Post (or Save): the shot goes through `NightPhotoCapture.post`, and the button
    /// follows it (`PostProgress`).
    private func post(_ shot: TakenShot) {
        guard posting.phase == .ready else { return }
        let night = liveNight
        let posts = !NightPhotoCapture.keepsOnPhone(night, appState: appState)
        posting.start(posts: posts)
        let progress = posting
        let appState = self.appState
        Task { @MainActor in
            let outcome = await NightPhotoCapture.post(main: shot.main, inset: shot.inset, event: night,
                                                       stamp: shot.stamp, appState: appState)
            progress.finished(outcome)
        }
    }

    /// ✕ on the preview: the shot is dropped and the camera comes back.
    private func discard() {
        guard posting.phase == .ready else { return }
        Haptics.shared.play(.selection)
        shot = nil
        posting.reset()
        if access == .authorized { camera.start() }
    }

    /// The stamp as it is at the shutter: what the preview shows and what posts.
    private var stampNow: PhotoStamp {
        PhotoStamp.make(
            eventId: event.id,
            entries: appState.entries,
            drinkTypes: appState.allDrinkTypes,
            bac: currentBAC,
            showBAC: appState.userProfile.showBACOnPhotos
        )
    }

    /// Over the whole camera until "Got it", the notice's only answer (owner decision): the
    /// shutter and flash behind it can't be used. Close stays on top of it, so leaving the
    /// camera without agreeing is still one tap; the notice is owed again next time.
    private var postingNotice: some View {
        ZStack {
            Color.black.opacity(0.75)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                // Swallows taps: only "Got it" and Close answer it.
                .onTapGesture {}
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                noticeCard
                // The largest text sizes.
                ScrollView {
                    noticeCard
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                }
            }
            // Clear of Close.
            .padding(.top, 52)
            VStack {
                topBar(showsFlash: false)
                Spacer()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var noticeCard: some View {
        VStack(spacing: 20) {
            Text("Your night photos now post to your friends. Incognito nights stay on your phone.")
                .font(.headline)
                .foregroundStyle(AppColors.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            primaryButton("Got it") {
                var profile = appState.userProfile
                profile.photoPostsNoticeSeen = true
                appState.updateUserProfile(profile)
            }
        }
        .padding(24)
        .frame(maxWidth: 360)
        .premiumCard(radius: 22)
        .padding(.horizontal, 24)
    }

    // MARK: - Camera

    /// Off while the one-time notice is owed, so no photo posts before it is answered.
    private var canShoot: Bool {
        PhotoNoticeGate.shutterEnabled(
            cameraReady: camera.status == .running && !camera.isInterrupted && !camera.isCapturing,
            isIncognito: liveNight.isIncognito,
            hasUsername: appState.postingIdentity.mayPost,
            seen: appState.userProfile.photoPostsNoticeSeen
        )
    }

    private var cameraScreen: some View {
        VStack(spacing: 0) {
            topBar(showsFlash: true)
            GeometryReader { geometry in
                let size = Self.previewSize(fitting: geometry.size)
                preview(size: size)
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            }
            VStack(spacing: 0) {
                stampLine
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                bottomBar
                    .padding(.top, 14)
                    .padding(.bottom, 12)
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                controlsHeight = height
            }
        }
        // A toast up over the camera ("Posted" for the last shot, or one turned down) sits
        // above the stamp and the shutter, never on them; the claim goes as the camera does.
        .raisesToasts(by: controlsHeight, releaseAtOnce: true)
    }

    /// The biggest 3:4 portrait frame that fits.
    static func previewSize(fitting space: CGSize) -> CGSize {
        let width = max(0, min(space.width, space.height * 3 / 4))
        return CGSize(width: width, height: width * 4 / 3)
    }

    /// The big preview and the inset on it, placed by `DualCaptureLayout` like the saved
    /// photo. The front camera, big or small, is mirrored like a mirror; its photo isn't.
    private func preview(size: CGSize) -> some View {
        let inset = DualCaptureLayout.insetRect(in: size)
        let scale = DualCaptureLayout.scale(for: size)
        let mainLayer = camera.frontIsMain ? camera.frontPreviewLayer : camera.backPreviewLayer
        let insetLayer = camera.frontIsMain ? camera.backPreviewLayer : camera.frontPreviewLayer
        return ZStack(alignment: .topLeading) {
            DualCameraPreview(
                mainLayer: mainLayer,
                insetLayer: camera.hasFront ? insetLayer : nil,
                insetFrame: inset,
                insetCornerRadius: DualCaptureLayout.cornerRadius * scale,
                insetBorderWidth: DualCaptureLayout.borderWidth * scale,
                animatesSwap: !reduceMotion
            )
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: DualPreviewView.mainCornerRadius, style: .continuous))
            .accessibilityHidden(true)

            if camera.hasFront {
                // Tapping the inset swaps the two, and the shot follows: the big one here is
                // the big one in the post.
                Button(action: swapCameras) {
                    Color.clear
                        .frame(width: inset.width, height: inset.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, inset.minX)
                .padding(.top, inset.minY)
                // The Swap button beside the shutter does the same for VoiceOver.
                .accessibilityHidden(true)
            }

            if camera.isInterrupted {
                Text("Camera paused")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.6), in: Capsule())
                    .frame(width: size.width, height: size.height)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func topBar(showsFlash: Bool) -> some View {
        HStack {
            Button {
                close()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close camera")
            Spacer()
            if showsFlash {
                flashButton
            }
        }
        // Whom it is for, when it posts: a photo that stays on the phone says so by the stamp.
        .overlay {
            if postsToFriends {
                Text("Photo for your friends")
                    .dsText(.headline)
                    .foregroundStyle(DSColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, DSSize.touchTarget + DSSpacing.xs)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }

    /// The live night posts and I have a username: the shot goes to friends.
    private var postsToFriends: Bool {
        PhotoPosting.privateLine(isIncognito: liveNight.isIncognito,
                                 hasUsername: appState.postingIdentity.mayPost) == nil
    }

    private var flashButton: some View {
        Button {
            camera.isFlashOn.toggle()
            Haptics.shared.play(.selection)
        } label: {
            Image(systemName: camera.isFlashOn ? "bolt.fill" : "bolt.slash.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(camera.isFlashOn ? AppColors.accentWarm : Color.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(!camera.isFlashAvailable)
        .opacity(camera.isFlashAvailable ? 1 : 0.35)
        .accessibilityLabel("Flash")
        .accessibilityValue(camera.isFlashOn ? "On" : "Off")
    }

    /// "🍸 Margarita · drink 3 · 0.061%" on a dark chip, the BAC in its stage colour, as
    /// the post will show it: clamped to the server's limits, like the queued post. Incognito
    /// nights, and accounts without a username, say the photo stays on the phone.
    private var stampLine: some View {
        let stamp = PhotoStamp.make(
            eventId: event.id,
            entries: appState.entries,
            drinkTypes: appState.allDrinkTypes,
            bac: currentBAC,
            showBAC: appState.userProfile.showBACOnPhotos
        ).clampedToServerLimits()
        let privateLine = PhotoPosting.privateLine(isIncognito: liveNight.isIncognito,
                                                   hasUsername: appState.postingIdentity.mayPost)
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                if let glyph = stamp.glyph {
                    Text(glyph)
                        .font(.subheadline)
                }
                // The drink name gives way at large text sizes; the BAC never does.
                PhotoStampLabel(stamp: stamp, font: .subheadline.weight(.medium))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(stamp.spokenText)

            // The live night, like the notice and the shot: it may have turned incognito
            // (or back) since the camera opened.
            if let privateLine {
                Text(privateLine)
                    .font(.caption)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
            } else {
                // Friends' photos last a day (`SharedNight.expiresAt`).
                Text("Friends see it right after Post · gone in 24 h")
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var currentBAC: Double {
        _ = appState.bacTick
        return appState.currentBAC(for: event.id)
    }

    /// The stamp's text in white, its BAC part in the stage colour.
    static func stampText(_ stamp: PhotoStamp) -> AttributedString {
        let full = stamp.text
        var plain = AttributedString(full)
        plain.foregroundColor = AppColors.text
        guard let bac = stamp.bac else { return plain }
        let value = String(format: "%.3f%%", bac)
        guard full.hasSuffix(value) else { return plain }
        var result = AttributedString(String(full.dropLast(value.count)))
        result.foregroundColor = AppColors.text
        var bacPart = AttributedString(value)
        bacPart.foregroundColor = IntoxicationStage.stage(for: bac).color
        result += bacPart
        return result
    }

    /// The shutter in the middle, in thumb reach; Swap to its right.
    private var bottomBar: some View {
        ZStack {
            shutter
            if camera.hasFront {
                HStack {
                    Spacer()
                    Button(action: swapCameras) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(Color.white.opacity(0.14), in: Circle())
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Swap cameras")
                }
                .padding(.horizontal, 32)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var shutter: some View {
        Button(action: takePhoto) {
            ZStack {
                Circle()
                    .strokeBorder(Color.white, lineWidth: 5)
                Circle()
                    .fill(Color.white)
                    .padding(9)
            }
            .frame(width: 72, height: 72)
            .contentShape(Circle())
        }
        .buttonStyle(ShutterPressStyle())
        .disabled(!canShoot)
        .opacity(canShoot ? 1 : 0.4)
        .accessibilityLabel("Take photo")
    }

    /// The preview animates the swap itself (`DualPreviewView`).
    private func swapCameras() {
        camera.swapCameras()
        Haptics.shared.play(.selection)
    }

    private func takePhoto() {
        guard canShoot else { return }
        Haptics.shared.play(.light)
        if !reduceMotion {
            flashOpacity = 1
            // A separate update, or the fade would merge with the jump to white.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(30))
                withAnimation(.easeOut(duration: 0.3)) { flashOpacity = 0 }
            }
        }
        // The controller itself, not the state object: the view may be gone when the shot
        // lands, and reading a state object then would make a fresh controller.
        let controller = self.camera
        let stamp = stampNow
        let showPreview: (TakenShot) -> Void = { shot = $0 }
        Task { @MainActor in
            do {
                // Throws `.cancelled` if the camera was closed or stopped meanwhile. Comes
                // back arranged as the preview was when the shutter fired.
                let photos = try await controller.capture()
                showPreview(TakenShot(main: photos.main, inset: photos.inset, stamp: stamp))
                // Resting under the preview; ✕ starts it again.
                controller.stop()
            } catch DualCameraError.cancelled {
                // Closed while the shot was out: the photos are dropped, without a word.
            } catch {
                // Nothing was taken; the camera stays open to try again.
                Haptics.shared.play(.warning)
                UIAccessibility.post(notification: .announcement, argument: "Couldn't take the photo. Try again.")
            }
        }
    }

    // MARK: - Permission and placeholders

    /// Before the system prompt: what the camera is for, then Continue asks. Denied or
    /// restricted: the same screen, with Settings the only way back.
    private func permission(denied: Bool) -> some View {
        VStack(spacing: 0) {
            topBar(showsFlash: false)
            // At the largest text sizes on a small phone it scrolls, so "Open Settings"
            // (or Continue) can always be reached; Close stays above it.
            ViewThatFits(in: .vertical) {
                VStack(spacing: 0) {
                    Spacer(minLength: 24)
                    permissionContent(denied: denied)
                    Spacer(minLength: 24)
                }
                ScrollView {
                    permissionContent(denied: denied)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                }
            }
        }
    }

    private func permissionContent(denied: Bool) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "camera.fill")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(AppColors.accent)
                .frame(width: 88, height: 88)
                .background(AppColors.accentDim, in: Circle())
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Photos post to your friends during a night.")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(AppColors.text)
                if denied {
                    Text("Turn on the camera for TrackSip in Settings.")
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            permissionButton(denied: denied)
        }
        .padding(.horizontal, 32)
    }

    @ViewBuilder
    private func permissionButton(denied: Bool) -> some View {
        if denied {
            primaryButton("Open Settings") {
                openSettings()
            }
        } else {
            primaryButton("Continue") {
                requestAccess()
            }
        }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(url)
    }

    private func requestAccess() {
        Task { @MainActor in
            _ = await AVCaptureDevice.requestAccess(for: .video)
            access = CameraAccess.current
        }
    }

    private func primaryButton(_ title: String, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.black)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(minWidth: 200, minHeight: 50)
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

    /// No camera here, or it couldn't start: say so, with only Close.
    private func placeholder(_ title: String, detail: String?) -> some View {
        VStack(spacing: 0) {
            topBar(showsFlash: false)
            Spacer(minLength: 24)
            VStack(spacing: 12) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(AppColors.textSecondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                    .foregroundStyle(AppColors.text)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
            Spacer(minLength: 24)
        }
    }
}

// MARK: - After the shot

/// What every night camera (the hub's, the night screen's, the lock screen's) does with a
/// shot once Post (or Save) is tapped on its preview: saves it to the night and, unless it
/// stays on the phone (`keepsOnPhone`: incognito, no username, the night over, or the
/// notice owed), queues it; once the server confirms it, "Posted" with Undo shows for 5 s
/// in a toast (`showPosted`), which dims nothing and never
/// takes a notice's place, so shots in quick succession each get their own (the newest
/// wins). A photo kept on the phone is saved with only a light tap, and "Saved to your
/// night" for VoiceOver: never "Posted".
/// A photo saved to the night that couldn't be queued says "Couldn't post this photo.
/// It's saved in your night."; one that couldn't even be saved says "Couldn't save this
/// photo."
enum NightPhotoCapture {
    /// How long "Posted" offers Undo.
    static let undoSeconds: Double = 5

    /// Wakes `postNightPhoto` as a night camera opens on a night that posts, or as the app
    /// comes back to the front with that night running, at most once a minute (`PostWarmUp`):
    /// the post a moment later then lands on a warm server.
    static func warmUp(_ night: NightEvent, appState: AppState) {
        guard !keepsOnPhone(night, appState: appState) else { return }
        FirebaseManager.shared.warmPostNightPhoto()
    }

    /// `main` is the big photo of the post, `inset` the small one, as the camera arranged
    /// them at the shutter; `stamp` the one the preview showed. Says what became of it.
    @discardableResult
    static func post(main: UIImage, inset: UIImage?, event: NightEvent, stamp: PhotoStamp,
                     appState: AppState) async -> CaptureOutcome {
        // The night as it is now: it may have turned incognito while the camera was up.
        let current = appState.events.first { $0.id == event.id } ?? event
        let night: NightEvent
        if keepsOnPhone(current, appState: appState) {
            // Saved exactly like an incognito shot: on the phone, never queued.
            var kept = current
            kept.incognito = true
            night = kept
        } else {
            night = current
        }
        do {
            let outcome = await PhotoPostCenter.shared.postCapture(main: main, inset: inset, event: night, stamp: stamp)
            // An open night screen recounts its photos.
            appState.nightPhotoRevision += 1
            // The camera buttons stop saying "Add photo" once the night has its photo.
            if case .notSaved = outcome {} else { appState.photoTaken(on: night.id) }
            switch outcome {
            case .queued:
                // "Posted · Undo" comes when the server confirms it (`showPosted`), never
                // before: until then its card on the hub says "Posting…".
                Haptics.shared.play(.light)
                // The trace of this post reaches the server even if the app ends soon after.
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(20))
                    FirebaseManager.shared.sendPostTrace()
                }
                UIAccessibility.post(
                    notification: .announcement,
                    argument: NSAttributedString(
                        string: "Posting",
                        attributes: [.accessibilitySpeechQueueAnnouncement: true]
                    )
                )
            case .savedPrivately:
                Haptics.shared.play(.light)
                // No toast on an incognito night, so VoiceOver hears it said. Queued behind
                // what it is saying already, such as the screen the camera closed onto.
                UIAccessibility.post(
                    notification: .announcement,
                    argument: NSAttributedString(
                        string: "Saved to your night",
                        attributes: [.accessibilitySpeechQueueAnnouncement: true]
                    )
                )
            case .savedNotQueued:
                Haptics.shared.play(.warning)
                ToastCenter.shared.show(Toast(
                    icon: "exclamationmark.circle.fill",
                    tone: .danger,
                    message: "Couldn't post this photo. It's saved in your night."
                ))
            case .notSaved:
                Haptics.shared.play(.warning)
                ToastCenter.shared.show(Toast(
                    icon: "exclamationmark.circle.fill",
                    tone: .danger,
                    message: "Couldn't save this photo."
                ))
            }
            return outcome
        }
    }

    /// A shot that must stay on the phone: the night is incognito; my profile is known to
    /// have no username, so there is no shared night to post to (one not loaded yet may
    /// post: the server drops a post without a username); the night is no longer the running one (the
    /// server would turn it down as over); or the one-time notice is still owed. The
    /// camera's shutter is off while the notice is owed, so that last case is only a shot
    /// already out when the night stopped being incognito: no photo ever posts before "Got
    /// it".
    static func keepsOnPhone(_ night: NightEvent, appState: AppState) -> Bool {
        let hasUsername = appState.postingIdentity.mayPost
        guard PhotoPosting.posts(isIncognito: night.isIncognito, hasUsername: hasUsername) else { return true }
        guard appState.activeEvent?.id == night.id else { return true }
        return PhotoNoticeGate.mustShow(isIncognito: night.isIncognito, hasUsername: hasUsername,
                                        seen: appState.userProfile.photoPostsNoticeSeen)
    }

    /// The server confirmed a post (`PhotoPostCenter.didPost`): the success tap now, as the
    /// preview's button says "Posted" or the card turns into the posted one, and "Posted ·
    /// Undo" once no night camera is up, its Undo there from its first frame and its 5 s
    /// counting from then.
    static func posted(_ notice: PostedNotice, appState: AppState) {
        PostTrace.log("heard", "photo=\(PostTrace.short(notice.photoId)) camera=\(NightCameraPresence.isShowing)")
        Haptics.shared.play(.success)
        NightCameraPresence.whenGone {
            showPosted(notice, appState: appState)
        }
    }

    /// "Posted · Undo".
    static func showPosted(_ notice: PostedNotice, appState: AppState) {
        PostTrace.log("toast", "photo=\(PostTrace.short(notice.photoId))")
        let toast = Toast(
            icon: "checkmark",
            tone: .success,
            message: "Posted",
            action: ToastAction("Undo") {
                Task { @MainActor in
                    // Takes the photo off the night and the post off the feed.
                    await PhotoPostCenter.shared.delete(localAssetId: notice.localAssetId)
                    appState.nightPhotoRevision += 1
                }
            }
        )
        ToastCenter.shared.show(toast, for: undoSeconds)
    }
}

/// Shrinks the shutter a touch while pressed, without the shrink under Reduce Motion.
private struct ShutterPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Preview layers

/// Hosts both of the controller's preview layers in one view, so a swap only trades their
/// frames: the big one shrinks into the inset (on top, gaining the white edge) while the
/// inset grows to fill the frame.
struct DualCameraPreview: UIViewRepresentable {
    let mainLayer: AVCaptureVideoPreviewLayer
    /// nil while only the back camera runs.
    let insetLayer: AVCaptureVideoPreviewLayer?
    let insetFrame: CGRect
    let insetCornerRadius: CGFloat
    let insetBorderWidth: CGFloat
    let animatesSwap: Bool

    func makeUIView(context: Context) -> DualPreviewView {
        let view = DualPreviewView()
        view.backgroundColor = .black
        // Taps go to the SwiftUI button over the inset.
        view.isUserInteractionEnabled = false
        apply(to: view)
        return view
    }

    func updateUIView(_ view: DualPreviewView, context: Context) {
        apply(to: view)
    }

    private func apply(to view: DualPreviewView) {
        view.show(
            main: mainLayer,
            inset: insetLayer,
            insetFrame: insetFrame,
            insetCornerRadius: insetCornerRadius,
            insetBorderWidth: insetBorderWidth,
            animatesSwap: animatesSwap
        )
    }
}

final class DualPreviewView: UIView {
    /// The posts' corner radius.
    static let mainCornerRadius: CGFloat = 16

    private var mainLayer: AVCaptureVideoPreviewLayer?
    private var insetLayer: AVCaptureVideoPreviewLayer?
    private var insetFrame = CGRect.zero
    private var insetCornerRadius: CGFloat = 0
    private var insetBorderWidth: CGFloat = 0

    func show(main: AVCaptureVideoPreviewLayer, inset: AVCaptureVideoPreviewLayer?, insetFrame: CGRect,
              insetCornerRadius: CGFloat, insetBorderWidth: CGFloat, animatesSwap: Bool) {
        let swapped = mainLayer != nil && main !== mainLayer
        let shown = [main, inset].compactMap { $0 }
        for old in [mainLayer, insetLayer].compactMap({ $0 }) where !shown.contains(where: { $0 === old }) {
            old.removeFromSuperlayer()
        }
        for previewLayer in shown where previewLayer.superlayer !== layer {
            previewLayer.masksToBounds = true
            previewLayer.cornerCurve = .continuous
            previewLayer.borderColor = UIColor.white.cgColor
            layer.addSublayer(previewLayer)
        }
        mainLayer = main
        insetLayer = inset
        self.insetFrame = insetFrame
        self.insetCornerRadius = insetCornerRadius
        self.insetBorderWidth = insetBorderWidth
        layoutPreviews(animated: swapped && animatesSwap)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutPreviews(animated: false)
    }

    private func layoutPreviews(animated: Bool) {
        // The new inset goes on top at once, so the big one shrinks over the one growing.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mainLayer?.zPosition = 0
        insetLayer?.zPosition = 1
        CATransaction.commit()

        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.4)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1))
        } else {
            CATransaction.setDisableActions(true)
        }
        if let mainLayer {
            mainLayer.frame = bounds
            mainLayer.cornerRadius = Self.mainCornerRadius
            mainLayer.borderWidth = 0
        }
        if let insetLayer {
            insetLayer.frame = insetFrame
            insetLayer.cornerRadius = insetCornerRadius
            insetLayer.borderWidth = insetBorderWidth
        }
        CATransaction.commit()
    }
}
