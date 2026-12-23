import AVFoundation
import CoreImage
import Foundation

nonisolated enum ReelError: LocalizedError {
    case noPhotos, encoding

    var errorDescription: String? {
        self == .noPhotos ? String(localized: "None of this night's photos could be read on this phone.")
            : String(localized: "The video could not be written. Try again.")
    }
}

/// Writes a `ReelPlan` as H.264: 1080×1920, 30 fps, BT.709, no sound, each frame its layers on
/// black. `plates` are images drawn at `ReelPlan.scale` (`RecapVideo`), each filling its
/// `ReelPlan.frame(of:)`. A cancelled or failed encode leaves no file at `url`.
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
/// but `stopped`, which a cancel sets from anywhere behind `lock`. `done` is resumed once, on
/// `queue`: when the frames are written, when the writer fails, or on a cancel, even if the
/// writer never asks again.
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
    private var done: CheckedContinuation<Void, Error>?

    init(plan: ReelPlan, plates: [ReelPlan.Plate: Data], url: URL, progress: @escaping @Sendable (Double) -> Void) throws {
        self.plan = plan
        self.progress = progress
        images = plates.compactMapValues { CIImage(data: $0, options: [.applyOrientationProperty: true]) }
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
        queue.async { [self] in
            self.done = done
            // Weak: a cancelled input never finishes, so it keeps its block, and the block the job.
            input.requestMediaDataWhenReady(on: queue) { [weak self] in self?.write() }
        }
    }

    func cancel() {
        lock.withLock { stopped = true }
        queue.async { [self] in fail(CancellationError()) }
    }

    /// Writes while the writer takes more, then finishes. A writer that failed between two calls
    /// may never call again, so its state is read on each.
    private func write() {
        while !failed, input.isReadyForMoreMediaData, next < plan.frameCount, !lock.withLock({ stopped }) {
            guard append(frame: next) else { return fail(writer.error ?? ReelError.encoding) }
            next += 1
            progress(Double(next) / Double(plan.frameCount))
        }
        if lock.withLock({ stopped }) { return fail(CancellationError()) }
        if failed { return fail(writer.error ?? ReelError.encoding) }
        guard next == plan.frameCount, !finished, let done else { return }
        finished = true
        input.markAsFinished()
        writer.endSession(atSourceTime: time(of: next))
        writer.finishWriting { [self] in
            if writer.status == .completed { done.resume() } else { done.resume(throwing: writer.error ?? ReelError.encoding) }
        }
    }

    private var failed: Bool { [.failed, .cancelled].contains(writer.status) }

    private func fail(_ error: Error) {
        guard !finished, let done else { return }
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
            let fill = layer.scale * max(place.width * scale / size.width, place.height * scale / size.height)
            let moved = image.cropped(to: CGRect(x: 0, y: 0, width: size.width * layer.reveal, height: size.height))
                .transformed(by: CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
                    .concatenating(CGAffineTransform(scaleX: fill, y: fill))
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
