import AVFoundation
import Combine
import CoreMedia
import SwiftUI
import UIKit

// MARK: - Layout

/// Where the small photo sits on the big one, in the saved photo and in the live camera.
/// Sizes are in the units of the size passed in. The 16 pt margin, 12 pt corners and 3 pt
/// white edge are points on a post shown `referenceWidth` wide, scaled to that width, so a
/// 1440-px photo gets a 64-px margin, 48-px corners and a 12-px edge.
nonisolated enum DualCaptureLayout {
    /// About how wide a post shows on a phone: a 393 pt screen less 16 pt margins.
    static let referenceWidth: CGFloat = 360
    static let margin: CGFloat = 16
    static let cornerRadius: CGFloat = 12
    static let borderWidth: CGFloat = 3

    /// Points on a post, in the units of `size`.
    static func scale(for size: CGSize) -> CGFloat {
        size.width / referenceWidth
    }

    /// 28% of the width, 3:4 portrait, 16 pt (scaled) in from the top-left.
    static func insetRect(in size: CGSize) -> CGRect {
        let s = scale(for: size)
        // × 28 / 100 rather than × 0.28: exact for whole widths.
        let width = size.width * 28 / 100
        return CGRect(x: margin * s, y: margin * s, width: width, height: width * 4 / 3)
    }

    /// The big photo with the small one drawn into `insetRect`: rounded, with a white edge,
    /// filled without stretching. The big photo itself when there is no small one. Either
    /// camera can be the big one (`CapturePair`).
    /// `place` moves the small photo's frame from the top-left corner (the recap video's editor).
    static func composite(main: UIImage, inset: UIImage?,
                          place: (CGRect, CGSize) -> CGRect = { rect, _ in rect }) -> UIImage {
        guard let inset else { return main }
        let size = main.size
        guard size.width > 0, size.height > 0 else { return main }
        let s = scale(for: size)
        let rect = place(insetRect(in: size), size)
        let edge = borderWidth * s
        let radius = cornerRadius * s
        let format = UIGraphicsImageRendererFormat()
        format.scale = main.scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            main.draw(in: CGRect(origin: .zero, size: size))
            UIColor.white.setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: radius).fill()
            let photo = rect.insetBy(dx: edge, dy: edge)
            UIBezierPath(roundedRect: photo, cornerRadius: max(0, radius - edge)).addClip()
            inset.draw(in: aspectFill(inset.size, in: photo))
        }
    }

    /// `content` scaled to cover `rect`, centred on it; the caller clips the overflow.
    static func aspectFill(_ content: CGSize, in rect: CGRect) -> CGRect {
        guard content.width > 0, content.height > 0 else { return rect }
        let factor = max(rect.width / content.width, rect.height / content.height)
        let width = content.width * factor
        let height = content.height * factor
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }
}

/// A shot's two photos as they post and are saved: the one big in the live view when the
/// shutter fired is `main`, the other is `inset`, like BeReal.
nonisolated enum CapturePair {
    /// The back photo big and the front one small, or the other way round when the front
    /// camera was the big one (`frontIsMain`). Without a front photo the back one is big,
    /// alone, whatever the live view showed.
    static func ordered<Photo>(back: Photo, front: Photo?, frontIsMain: Bool) -> (main: Photo, inset: Photo?) {
        guard frontIsMain, let front else { return (main: back, inset: front) }
        return (main: front, inset: back)
    }
}

// MARK: - Controller

nonisolated enum DualCameraError: Error {
    /// The session isn't running (no camera, not started, or stopped mid-shot).
    case unavailable
    /// A shot is already being taken.
    case busy
    /// The camera answered without a usable photo.
    case noPhoto
    /// The camera was stopped or closed while the shot was out; the photos are dropped.
    case cancelled
}

/// The night camera's session. On a multi-cam device the back and front cameras run
/// together and one press captures both; elsewhere the back camera runs alone and the
/// front photo is nil. All session work happens on a private serial queue (see
/// `DualCaptureEngine`); the published state is the main actor's.
final class DualCameraController: NSObject, ObservableObject {
    enum Status: Equatable {
        /// Not started, or stopped.
        case idle
        case running
        /// No camera could be set up.
        case unavailable
    }

    @Published var isFlashOn = false
    /// The front camera is the big one: in the live view, and so in a shot taken meanwhile
    /// (`capture()`).
    @Published var frontIsMain = false
    @Published private(set) var status: Status = .idle
    /// Another app, Split View or the system took the camera for now.
    @Published private(set) var isInterrupted = false
    /// False until both cameras are set up, and always on a single-camera session.
    @Published private(set) var hasFront = false
    @Published private(set) var isFlashAvailable = false
    @Published private(set) var isCapturing = false

    private let engine: DualCaptureEngine
    /// Goes up on every `stop()`. A shot taken under an older value is dropped.
    private var generation = 0

    var backPreviewLayer: AVCaptureVideoPreviewLayer { engine.backPreview }
    var frontPreviewLayer: AVCaptureVideoPreviewLayer { engine.frontPreview }

    /// False where there is no camera at all, like the Simulator.
    nonisolated static var hasCamera: Bool {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
    }

    override init() {
        engine = DualCaptureEngine()
        super.init()
        engine.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in self?.apply(event) }
        }
    }

    deinit {
        engine.stop()
    }

    /// Sets the cameras up the first time, then runs them. Safe to call again.
    func start() {
        engine.start()
    }

    /// Safe to call again, or before `start()`. A shot still being taken is dropped: its
    /// `capture()` throws `.cancelled` instead of handing the photos on, so nothing taken
    /// is posted after Close, the camera going away, or the app leaving.
    func stop() {
        generation += 1
        engine.stop()
    }

    func swapCameras() {
        guard hasFront else { return }
        frontIsMain.toggle()
    }

    /// Both cameras at once, arranged as the live view showed them when the shutter fired:
    /// the big one is `main`, the small one `inset` (`CapturePair`). The back photo is
    /// required; a front photo that fails is left out (nil) rather than losing the shot,
    /// and the back one is then `main`. The front photo is as the camera saw it, not
    /// mirrored, the way friends see you.
    func capture() async throws -> (main: UIImage, inset: UIImage?) {
        guard !isCapturing else { throw DualCameraError.busy }
        isCapturing = true
        defer { isCapturing = false }
        let shot = generation
        // The arrangement as the shutter fires: a swap while the photos come in doesn't
        // change this shot.
        let frontWasMain = frontIsMain
        let photos: (back: UIImage, front: UIImage?)
        do {
            photos = try await engine.capture(flash: isFlashOn && isFlashAvailable)
        } catch {
            // A shot that failed because the camera was stopped under it was dropped, too.
            if shot != generation { throw DualCameraError.cancelled }
            throw error
        }
        guard shot == generation else { throw DualCameraError.cancelled }
        return CapturePair.ordered(back: photos.back, front: photos.front, frontIsMain: frontWasMain)
    }

    private func apply(_ event: DualCameraEvent) {
        switch event {
        case .configured(let front, let flash):
            hasFront = front
            isFlashAvailable = flash
            if !front { frontIsMain = false }
            if !flash { isFlashOn = false }
        case .unavailable:
            status = .unavailable
        case .status(let running, let interrupted):
            isInterrupted = interrupted
            if status != .unavailable { status = running ? .running : .idle }
        }
    }
}

// MARK: - Session

/// What the session tells the controller, from its queue.
private nonisolated enum DualCameraEvent {
    case configured(hasFront: Bool, flashAvailable: Bool)
    case unavailable
    case status(running: Bool, interrupted: Bool)
}

/// Owns the capture session. Everything that touches the session, its devices or its
/// outputs runs on `queue`; the preview layers are made once, here, and get their
/// connections on the queue. Multi-cam: inputs and outputs are added without
/// connections and each port is wired by hand to its photo output and preview layer.
/// The same wiring serves the single-camera session.
private nonisolated final class DualCaptureEngine: @unchecked Sendable {
    let session: AVCaptureSession
    let backPreview: AVCaptureVideoPreviewLayer
    let frontPreview: AVCaptureVideoPreviewLayer
    /// Set once, before the first `start()`.
    var onEvent: (@Sendable (DualCameraEvent) -> Void)?

    // Nested types don't inherit `nonisolated`; without it they'd be the main actor's.
    private nonisolated enum Setup { case notConfigured, configured, failed }

    private nonisolated struct Camera {
        let device: AVCaptureDevice
        let input: AVCaptureDeviceInput
    }

    private let queue = DispatchQueue(label: "SipTrack.camera.session")
    /// The same session as `session` when multi-cam is supported.
    private let multiCam: AVCaptureMultiCamSession?
    private let backOutput = AVCapturePhotoOutput()
    private let frontOutput = AVCapturePhotoOutput()

    // Queue only.
    private var setup = Setup.notConfigured
    private var backDevice: AVCaptureDevice?
    private var hasFront = false
    private var wantsRunning = false
    private var capturing: PairCapture?
    private var observers: [NSObjectProtocol] = []

    init() {
        let multi = AVCaptureMultiCamSession.isMultiCamSupported
        let session: AVCaptureSession = multi ? AVCaptureMultiCamSession() : AVCaptureSession()
        self.session = session
        multiCam = session as? AVCaptureMultiCamSession
        backPreview = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
        frontPreview = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
        for layer in [backPreview, frontPreview] {
            layer.videoGravity = .resizeAspectFill
            layer.backgroundColor = UIColor.black.cgColor
        }
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func start() {
        queue.async { [self] in
            wantsRunning = true
            configureIfNeeded()
            guard setup == .configured, !session.isRunning else { return }
            session.startRunning()
            report()
        }
    }

    func stop() {
        queue.async { [self] in
            wantsRunning = false
            guard session.isRunning else { return }
            session.stopRunning()
            report()
        }
    }

    func capture(flash: Bool) async throws -> (back: UIImage, front: UIImage?) {
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<(back: UIImage, front: UIImage?), Error>) in
            queue.async { [self] in
                begin(PairCapture(continuation: continuation), flash: flash)
            }
        }
    }

    private func report() {
        onEvent?(.status(running: session.isRunning, interrupted: session.isInterrupted))
    }

    // MARK: Setup

    /// Adds the cameras once: the back camera, and on a multi-cam session the front one
    /// too. If the pair can't be added, or costs more hardware than the session allows,
    /// the back camera runs alone.
    private func configureIfNeeded() {
        guard setup == .notConfigured else { return }
        observeSession()
        session.beginConfiguration()
        if multiCam == nil, session.canSetSessionPreset(.photo) {
            session.sessionPreset = .photo
        }
        let backCamera = addCamera(.back, output: backOutput, preview: backPreview, mirrorsPreview: false)
        var frontCamera: Camera?
        if backCamera != nil, multiCam != nil {
            frontCamera = addCamera(.front, output: frontOutput, preview: frontPreview, mirrorsPreview: true)
        }
        session.commitConfiguration()

        // With the cameras in, pick formats the session can afford; failing that for the
        // pair, the back camera alone.
        if let backCamera, let pair = frontCamera, !fitHardwareCost([backCamera.device, pair.device]) {
            session.beginConfiguration()
            remove(pair, output: frontOutput)
            session.commitConfiguration()
            frontCamera = nil
        }
        guard let back = backCamera, frontCamera != nil || fitHardwareCost([back.device]) else {
            if let backCamera {
                session.beginConfiguration()
                remove(backCamera, output: backOutput)
                session.commitConfiguration()
            }
            setup = .failed
            onEvent?(.unavailable)
            return
        }
        backDevice = back.device
        hasFront = frontCamera != nil
        Self.sizePhotos(backOutput, device: back.device)
        if let frontCamera {
            Self.sizePhotos(frontOutput, device: frontCamera.device)
        }
        setup = .configured
        let flashAvailable = backOutput.supportedFlashModes.contains(.on) || back.device.hasTorch
        onEvent?(.configured(hasFront: hasFront, flashAvailable: flashAvailable))
    }

    /// One camera wired to its photo output and preview layer, both in portrait. The
    /// photo stays as the camera sees it; only a front preview is mirrored, like a mirror.
    /// Leaves nothing behind when any step fails.
    private func addCamera(_ position: AVCaptureDevice.Position, output: AVCapturePhotoOutput,
                           preview: AVCaptureVideoPreviewLayer, mirrorsPreview: Bool) -> Camera? {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input)
        else { return nil }
        session.addInputWithNoConnections(input)
        let camera = Camera(device: device, input: input)
        guard session.canAddOutput(output) else {
            remove(camera, output: output)
            return nil
        }
        session.addOutputWithNoConnections(output)

        guard let port = input.ports(for: .video, sourceDeviceType: device.deviceType,
                                     sourceDevicePosition: position).first
        else {
            remove(camera, output: output)
            return nil
        }
        let photoConnection = AVCaptureConnection(inputPorts: [port], output: output)
        guard session.canAddConnection(photoConnection) else {
            remove(camera, output: output)
            return nil
        }
        session.addConnection(photoConnection)
        let previewConnection = AVCaptureConnection(inputPort: port, videoPreviewLayer: preview)
        guard session.canAddConnection(previewConnection) else {
            remove(camera, output: output)
            return nil
        }
        session.addConnection(previewConnection)

        for connection in [photoConnection, previewConnection] where connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        if photoConnection.isVideoMirroringSupported {
            photoConnection.automaticallyAdjustsVideoMirroring = false
            photoConnection.isVideoMirrored = false
        }
        if previewConnection.isVideoMirroringSupported {
            previewConnection.automaticallyAdjustsVideoMirroring = false
            previewConnection.isVideoMirrored = mirrorsPreview
        }
        return camera
    }

    private func remove(_ camera: Camera, output: AVCapturePhotoOutput) {
        for connection in session.connections
        where connection.inputPorts.contains(where: { $0.input === camera.input }) {
            session.removeConnection(connection)
        }
        if session.outputs.contains(output) { session.removeOutput(output) }
        if session.inputs.contains(camera.input) { session.removeInput(camera.input) }
    }

    /// A multi-cam session won't run above a hardware cost of 1. Every camera starts on a
    /// modest 4:3 format (up to 1920 × 1440, plenty for a 1440-px post), then steps down,
    /// the last camera (the front) first, until it fits. Always true on a single-camera
    /// session.
    private func fitHardwareCost(_ devices: [AVCaptureDevice]) -> Bool {
        guard let multiCam else { return true }
        for device in devices {
            let formats = Self.multiCamFormats(device)
            if let format = formats.first(where: { Self.dimensions($0).width <= 1920 }) ?? formats.last {
                Self.setFormat(format, on: device)
            }
        }
        for device in devices.reversed() where multiCam.hardwareCost > 1 {
            for format in Self.multiCamFormats(device)
            where Self.pixels(format) < Self.pixels(device.activeFormat) {
                Self.setFormat(format, on: device)
                if multiCam.hardwareCost <= 1 { break }
            }
        }
        return multiCam.hardwareCost <= 1
    }

    /// The device's 4:3 formats that can run in a multi-cam session, largest first.
    private static func multiCamFormats(_ device: AVCaptureDevice) -> [AVCaptureDevice.Format] {
        device.formats
            .filter { format in
                let size = dimensions(format)
                return format.isMultiCamSupported && Int(size.width) * 3 == Int(size.height) * 4
            }
            .sorted { pixels($0) > pixels($1) }
    }

    private static func dimensions(_ format: AVCaptureDevice.Format) -> CMVideoDimensions {
        CMVideoFormatDescriptionGetDimensions(format.formatDescription)
    }

    private static func pixels(_ format: AVCaptureDevice.Format) -> Int {
        let size = dimensions(format)
        return Int(size.width) * Int(size.height)
    }

    private static func setFormat(_ format: AVCaptureDevice.Format, on device: AVCaptureDevice) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        device.activeFormat = format
        device.unlockForConfiguration()
    }

    /// The smallest photo at least 1920 px on its long side (a 1440-px post with room to
    /// spare), else the largest the format offers.
    private static func sizePhotos(_ output: AVCapturePhotoOutput, device: AVCaptureDevice) {
        let sizes = device.activeFormat.supportedMaxPhotoDimensions
            .sorted { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }
        if let size = sizes.first(where: { max($0.width, $0.height) >= 1920 }) ?? sizes.last {
            output.maxPhotoDimensions = size
        }
    }

    // MARK: Interruptions

    private func observeSession() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            AVCaptureSession.wasInterruptedNotification,
            AVCaptureSession.interruptionEndedNotification,
            AVCaptureSession.didStartRunningNotification,
            AVCaptureSession.didStopRunningNotification
        ]
        observers = names.map { name in
            center.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in
                guard let self else { return }
                self.queue.async { [self] in self.report() }
            }
        }
        observers.append(
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) {
                [weak self] note in
                let reset = (note.userInfo?[AVCaptureSessionErrorKey] as? AVError)?.code == .mediaServicesWereReset
                guard let self else { return }
                self.queue.async { [self] in self.recover(restart: reset) }
            }
        )
    }

    /// After a runtime error the session has stopped. Media services resetting is the one
    /// worth starting again for, and only while the camera is still wanted.
    private func recover(restart: Bool) {
        report()
        guard restart, wantsRunning, setup == .configured, !session.isRunning else { return }
        session.startRunning()
        report()
    }

    // MARK: Capture

    private func begin(_ pair: PairCapture, flash: Bool) {
        guard capturing == nil else {
            pair.continuation.resume(throwing: DualCameraError.busy)
            return
        }
        guard setup == .configured, session.isRunning, let backDevice, Self.canShoot(backOutput) else {
            pair.continuation.resume(throwing: DualCameraError.unavailable)
            return
        }
        capturing = pair
        queue.asyncAfter(deadline: .now() + 5) { [self] in
            // A shot that never answered: hand back what came rather than lock the shutter.
            guard capturing === pair else { return }
            if pair.back == nil { pair.back = .failure(DualCameraError.noPhoto) }
            pair.expectsFront = false
            settle(pair)
        }
        let flashFires = flash && backOutput.supportedFlashModes.contains(.on)
        if flash, !flashFires, backDevice.hasTorch, setTorch(lit: true, device: backDevice) {
            // No photo flash with both cameras running: light the torch instead, and give
            // exposure a moment to settle under it.
            pair.torchLit = true
            queue.asyncAfter(deadline: .now() + 0.35) { [self] in
                shoot(pair, backFlash: false, frontFlash: flash)
            }
        } else {
            shoot(pair, backFlash: flashFires, frontFlash: flash)
        }
    }

    /// Both shutters, back to back on the queue, so the two photos are of the same moment.
    private func shoot(_ pair: PairCapture, backFlash: Bool, frontFlash: Bool) {
        guard capturing === pair else { return }
        guard session.isRunning, Self.canShoot(backOutput) else {
            pair.back = .failure(DualCameraError.unavailable)
            pair.expectsFront = false
            settle(pair)
            return
        }
        pair.expectsFront = hasFront && Self.canShoot(frontOutput)

        let back = PhotoDelegate { [self] result in
            queue.async { [self] in
                guard pair.back == nil else { return }
                pair.back = result
                settle(pair)
            }
        }
        pair.delegates.append(back)
        backOutput.capturePhoto(with: Self.settings(for: backOutput, flash: backFlash), delegate: back)

        guard pair.expectsFront else { return }
        let front = PhotoDelegate { [self] result in
            queue.async { [self] in
                guard pair.front == nil else { return }
                pair.front = result
                settle(pair)
            }
        }
        pair.delegates.append(front)
        frontOutput.capturePhoto(with: Self.settings(for: frontOutput, flash: frontFlash), delegate: front)
    }

    /// Answers once the back photo is in and the front one is in or not coming.
    private func settle(_ pair: PairCapture) {
        guard capturing === pair, let back = pair.back, !pair.expectsFront || pair.front != nil else { return }
        capturing = nil
        pair.delegates = []
        if pair.torchLit, let backDevice {
            _ = setTorch(lit: false, device: backDevice)
        }
        switch back {
        case .success(let image):
            pair.continuation.resume(returning: (back: image, front: try? pair.front?.get()))
        case .failure(let error):
            pair.continuation.resume(throwing: error)
        }
    }

    /// A photo output with no live connection throws an exception instead of failing.
    private static func canShoot(_ output: AVCapturePhotoOutput) -> Bool {
        guard let connection = output.connection(with: .video) else { return false }
        return connection.isEnabled && connection.isActive
    }

    private static func settings(for output: AVCapturePhotoOutput, flash: Bool) -> AVCapturePhotoSettings {
        let settings = AVCapturePhotoSettings()
        if flash, output.supportedFlashModes.contains(.on) {
            settings.flashMode = .on
        }
        let size = output.maxPhotoDimensions
        if size.width > 0, size.height > 0 {
            settings.maxPhotoDimensions = size
        }
        return settings
    }

    private func setTorch(lit: Bool, device: AVCaptureDevice) -> Bool {
        guard (try? device.lockForConfiguration()) != nil else { return false }
        defer { device.unlockForConfiguration() }
        guard lit else {
            device.torchMode = .off
            return true
        }
        guard device.isTorchModeSupported(.on) else { return false }
        return (try? device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)) != nil
    }
}

/// One shutter press: the two photos, and the delegates the outputs only hold weakly.
/// Touched only on the session queue.
private nonisolated final class PairCapture: @unchecked Sendable {
    let continuation: CheckedContinuation<(back: UIImage, front: UIImage?), Error>
    var back: Result<UIImage, Error>?
    var front: Result<UIImage, Error>?
    var expectsFront = false
    var torchLit = false
    var delegates: [PhotoDelegate] = []

    init(continuation: CheckedContinuation<(back: UIImage, front: UIImage?), Error>) {
        self.continuation = continuation
    }
}

/// Turns one photo output's answer into a `UIImage`, oriented by the photo's metadata.
private nonisolated final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let completion: @Sendable (Result<UIImage, Error>) -> Void

    init(completion: @escaping @Sendable (Result<UIImage, Error>) -> Void) {
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        if let error {
            completion(.failure(error))
            return
        }
        guard let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else {
            completion(.failure(DualCameraError.noPhoto))
            return
        }
        completion(.success(image))
    }

    /// The last call for every shot. After a photo above it changes nothing; it only
    /// matters when no photo came.
    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        completion(.failure(error ?? DualCameraError.noPhoto))
    }
}
