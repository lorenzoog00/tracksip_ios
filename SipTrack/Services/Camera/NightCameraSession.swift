import AVFoundation
import Combine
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

/// A shot on the preview: the photos as the camera arranged them (the big one, then the
/// small one or nil) and the stamp as it was at the shutter, which is what posts. Held in
/// memory only: nothing is saved or queued before Post, so Discard (or the app dying on
/// the preview) leaves nothing behind.
struct TakenShot: Identifiable {
    let id = UUID()
    let main: UIImage
    let inset: UIImage?
    let stamp: PhotoStamp
}


/// The night camera's capture side: the permission, the two cameras, and the shot on the
/// preview until Post or ✕. The screen shows it and sends it its intents.
@MainActor
final class NightCameraSession: ObservableObject {
    /// Its preview layers are what the screen draws (`DualCameraPreview`).
    let camera = DualCameraController()
    @Published private(set) var access = CameraAccess.current
    /// The shot on the preview, until Post or ✕.
    @Published private(set) var shot: TakenShot?
    private var cameraChanges: AnyCancellable?

    /// What became of a press of the shutter. `dropped`: the camera was closed or stopped
    /// while the shot was out. `failed`: nothing was taken; the camera stays open to try again.
    enum ShutterResult { case taken, dropped, failed }

    init() {
        cameraChanges = camera.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// Running, not taken by another app, and not already taking a shot.
    var isReady: Bool {
        camera.status == .running && !camera.isInterrupted && !camera.isCapturing
    }

    /// On screen, or back in front: reads the permission again and runs the cameras. Not
    /// under the preview: the camera rests until ✕.
    func resume() {
        access = .current
        if access == .authorized, shot == nil { camera.start() }
    }

    /// Off screen, in the background, or closing: a shot still being taken is dropped.
    func pause() {
        camera.stop()
    }

    /// Continue, before the system prompt: the system asks.
    func requestAccess() async {
        _ = await AVCaptureDevice.requestAccess(for: .video)
        resume()
    }

    /// Both cameras at once, arranged as the preview was when the shutter fired, with
    /// `stamp` as it was then; the camera rests under the preview that follows.
    func shoot(stamp: PhotoStamp) async -> ShutterResult {
        do {
            let photos = try await camera.capture()
            shot = TakenShot(main: photos.main, inset: photos.inset, stamp: stamp)
            camera.stop()
            return .taken
        } catch DualCameraError.cancelled {
            return .dropped
        } catch {
            return .failed
        }
    }

    /// ✕ on the preview: the shot is dropped and the camera comes back.
    func discard() {
        shot = nil
        resume()
    }
}
