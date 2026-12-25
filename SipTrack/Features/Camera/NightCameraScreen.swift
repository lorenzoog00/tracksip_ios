import SwiftUI
import UIKit

/// The night camera over its capture session (`NightCameraSession`). Whichever camera is big
/// when the shutter fires is the big photo of the post. After the shutter the photo shows as
/// it will post (`PostPreviewContent`): "Post" sends it and follows it until it is out, then
/// the camera closes; ✕ drops it and goes back to the camera. Nothing is saved or queued
/// before Post. A photo can only go to a running night: one ended from the watch or another
/// phone (or deleted) closes the camera, whichever way it was opened.
struct NightCameraScreen: View {
    let event: NightEvent
    let onClose: () -> Void

    @Environment(NightCameraStore.self) private var store

    var body: some View {
        NightCameraHost(event: event, store: store, onClose: onClose)
    }
}

/// What lives as long as the camera is up: its session, and its Post button's progress, made
/// by the store from the environment.
private struct NightCameraHost: View {
    let event: NightEvent
    let store: NightCameraStore
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @Environment(\.playHaptic) private var playHaptic
    @StateObject private var session = NightCameraSession()
    @StateObject private var posting: PostProgress
    /// Goes up with each photo taken, and the screen flashes white.
    @State private var flashes = 0
    /// This camera in `NightCameraPresence`.
    @State private var presenceID = UUID()

    init(event: NightEvent, store: NightCameraStore, onClose: @escaping () -> Void) {
        self.event = event
        self.store = store
        self.onClose = onClose
        _posting = StateObject(wrappedValue: store.progress())
    }

    private var night: NightEvent { store.night(event) }

    var body: some View {
        ZStack {
            if let shot = session.shot {
                PostPreviewContent(
                    model: .init(shot: shot, phase: posting.phase, keepsOnPhone: store.keepsOnPhone(night),
                                 privateLine: store.privateLine(for: night)),
                    actions: .init(post: { post(shot) }, discard: discard, close: {
                        posting.closing()
                        close()
                    })
                )
                .transition(.opacity)
            } else {
                let camera = session.camera
                NightCameraContent(model: model, actions: actions) {
                    [camera, hasFront = camera.hasFront, frontIsMain = camera.frontIsMain, reduceMotion] size in
                    AnyView(DualCameraPreview(camera: camera, size: size, hasFront: hasFront,
                                              frontIsMain: frontIsMain, animatesSwap: !reduceMotion))
                }
            }
        }
        .animation(DSMotion.fade, value: session.shot?.id)
        .overlay {
            DSColor.textPrimary
                .keyframeAnimator(initialValue: 0.0, trigger: flashes) { $0.opacity($1) } keyframes: { _ in
                    KeyframeTrack {
                        MoveKeyframe(1)
                        LinearKeyframe(1, duration: 0.03)
                        LinearKeyframe(0, duration: 0.3, timingCurve: .easeOut)
                    }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .statusBarHidden(true)
        .onAppear {
            NightCameraPresence.appeared(presenceID)
            // Upright whatever came before (a chart left free to turn, say).
            AppOrientation.allow(.portrait, in: PresentationAnchor.root()?.view.window?.windowScene)
            session.resume()
            // The post comes a moment later: wake the server now.
            store.warmUp(night)
        }
        .onDisappear {
            NightCameraPresence.disappeared(presenceID)
            session.pause()
        }
        .onChange(of: posting.phase) { _, phase in
            store.step("preview", "\(phase)")
            switch phase {
            case .posted: closeSoon(after: CameraPause.afterPosted)
            case .saved: closeSoon(after: CameraPause.afterSaved)
            case .done: close()
            case .ready, .posting, .slow, .rejected: break
            }
        }
        .onChange(of: store.activeEventId) { _, activeId in
            if activeId != event.id { close() }
        }
        // Notifications rather than the scene phase, so this also works when UIKit hosts the
        // camera (the lock-screen button).
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            session.pause()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            session.resume()
        }
    }

    private var model: NightCameraContent.Model {
        let night = self.night
        let camera = session.camera
        return .init(
            stage: .init(access: session.access, cameraStatus: camera.status),
            stamp: store.stamp(for: event.id),
            privateLine: store.privateLine(for: night),
            noticeOwed: store.noticeOwed(on: night),
            canShoot: store.shutterEnabled(on: night, cameraReady: session.isReady),
            isCapturing: camera.isCapturing,
            hasFront: camera.hasFront,
            isFlashOn: camera.isFlashOn,
            isFlashAvailable: camera.isFlashAvailable,
            isPaused: camera.isInterrupted
        )
    }

    private var actions: NightCameraContent.Actions {
        .init(
            close: close,
            toggleFlash: {
                session.camera.isFlashOn.toggle()
                playHaptic(.selection)
            },
            // The preview animates the swap itself (`DualPreviewView`).
            swap: {
                session.camera.swapCameras()
                playHaptic(.selection)
            },
            shoot: takePhoto,
            requestAccess: { Task { await session.requestAccess() } },
            openSettings: {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            },
            answerNotice: store.answerNotice
        )
    }

    /// Stops the camera, dropping a shot still being taken (or one on the preview, never
    /// posted), then closes. A shot already sent goes on posting from the queue.
    private func close() {
        session.pause()
        onClose()
    }

    private func closeSoon(after delay: Duration) {
        Task {
            await CameraPause.wait(delay)
            close()
        }
    }

    private func takePhoto() {
        guard store.shutterEnabled(on: night, cameraReady: session.isReady) else { return }
        playHaptic(.light)
        if !reduceMotion { flashes += 1 }
        let stamp = store.stamp(for: event.id)
        // The session itself, not the state object: the view may be gone when the shot
        // lands, and reading a state object then would make a fresh one.
        Task { [session, playHaptic] in
            guard await session.shoot(stamp: stamp) == .failed else { return }
            playHaptic(.warning)
            UIAccessibility.post(notification: .announcement, argument: String(localized: "Couldn't take the photo. Try again."))
        }
    }

    /// Post (or Save): the shot goes through the store, and the button follows it.
    private func post(_ shot: TakenShot) {
        guard posting.phase == .ready else { return }
        playHaptic(.light)
        let night = self.night
        posting.start(posts: !store.keepsOnPhone(night))
        Task { [posting, store] in
            posting.finished(await store.post(shot, on: night))
        }
    }

    /// ✕ on the preview: the shot is dropped and the camera comes back.
    private func discard() {
        guard posting.phase == .ready else { return }
        playHaptic(.selection)
        posting.reset()
        session.discard()
    }
}
