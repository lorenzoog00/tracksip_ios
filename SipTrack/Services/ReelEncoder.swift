import AVFoundation
import CoreImage
import Foundation

nonisolated enum ReelError: LocalizedError {
    case noPhotos, encoding

    var errorDescription: String? {
        self == .noPhotos ? "None of this night's photos could be read on this phone." : "The video could not be written. Try again."
    }
}

/// Writes a `ReelPlan` as H.264: 1080×1920, 30 fps, BT.709, no sound, each frame its layers on
/// black. `plates` are JPEG when opaque, PNG otherwise, at `ReelPlan.scale`
/// (`ReelPlateRenderer`). A cancelled or failed encode leaves no file at `url`.
nonisolated enum ReelEncoder {
    static func encode(_ plan: ReelPlan, plates: [ReelPlan.Plate: Data], to url: URL,
                       progress: @escaping @Sendable (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)
        do {
            let job = try ReelJob(plan: plan, plates: plates, url: url, progress: progress)
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { job.start($0) }
            } onCancel: {
                job.cancel()
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}

/// One encode. The writer asks for frames on `queue`, and all of this is touched only there,
/// but `stopped`, which a cancel sets from anywhere behind `lock`.
nonisolated private final class ReelJob: @unchecked Sendable {
    private static let bounds = CGRect(origin: .zero, size: CGSize(width: ReelPlan.canvas.width * ReelPlan.scale,
                                                                   height: ReelPlan.canvas.height * ReelPlan.scale))
    private let plan: ReelPlan
    private let progress: @Sendable (Double) -> Void
    private let images: [ReelPlan.Plate: CIImage]
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])
    private let queue = DispatchQueue(label: "tracksip.reel")
    private let lock = NSLock()
    private var stopped = false, finished = false, next = 0

    init(plan: ReelPlan, plates: [ReelPlan.Plate: Data], url: URL, progress: @escaping @Sendable (Double) -> Void) throws {
        self.plan = plan
        self.progress = progress
        images = plates.compactMapValues { CIImage(data: $0) }
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let size = Self.bounds.size
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000,
                                              AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ])
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
        ])
        guard writer.canAdd(input) else { throw ReelError.encoding }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ReelError.encoding }
        writer.startSession(atSourceTime: .zero)
    }

    func start(_ done: CheckedContinuation<Void, Error>) {
        input.requestMediaDataWhenReady(on: queue) { [self] in write(done) }
    }

    func cancel() {
        lock.withLock { stopped = true }
    }

    /// Writes while the writer takes more, then finishes; resumes `done` exactly once.
    private func write(_ done: CheckedContinuation<Void, Error>) {
        guard !finished else { return }
        while input.isReadyForMoreMediaData, next < plan.frameCount, !lock.withLock({ stopped }) {
            guard append(frame: next) else { return fail(done, writer.error ?? ReelError.encoding) }
            next += 1
            progress(Double(next) / Double(plan.frameCount))
        }
        if lock.withLock({ stopped }) { return fail(done, CancellationError()) }
        guard next == plan.frameCount else { return }
        finished = true
        input.markAsFinished()
        writer.endSession(atSourceTime: time(of: next))
        writer.finishWriting { [self] in
            if writer.status == .completed { done.resume() } else { done.resume(throwing: writer.error ?? ReelError.encoding) }
        }
    }

    private func fail(_ done: CheckedContinuation<Void, Error>, _ error: Error) {
        finished = true
        writer.cancelWriting()
        done.resume(throwing: error)
    }

    private func append(frame: Int) -> Bool {
        var buffer: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { return false }
        context.render(compose(frame), to: buffer, bounds: Self.bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return adaptor.append(buffer, withPresentationTime: time(of: frame))
    }

    /// The frame's layers on black, bottom first: an opaque plate is added, so the two photos
    /// of a crossfade sum to one; the others lie on top.
    private func compose(_ frame: Int) -> CIImage {
        plan.layers(atFrame: frame).reduce(CIImage(color: .black).cropped(to: Self.bounds)) { below, layer in
            guard layer.opacity > 0.001, let image = images[layer.plate] else { return below }
            let place = ReelPlan.frame(of: layer.plate), size = image.extent.size, scale = ReelPlan.scale
            let moved = image.cropped(to: CGRect(x: 0, y: 0, width: size.width * layer.reveal, height: size.height))
                .transformed(by: CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
                    .concatenating(CGAffineTransform(scaleX: layer.scale, y: layer.scale))
                    .concatenating(CGAffineTransform(translationX: (place.midX + layer.dx) * scale,
                                                     y: (ReelPlan.canvas.height - place.midY - layer.dy) * scale)))
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: layer.opacity)])
            return layer.plate.isOpaque
                ? moved.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: below])
                : moved.composited(over: below)
        }
    }

    private func time(of frame: Int) -> CMTime { CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(ReelPlan.fps)) }
}
