import AVFoundation
import CoreGraphics
import CoreVideo

/// Writes a recap's pages into a 1080 × 1920 H.264 movie: each page held for its time, and
/// a short dissolve from the page before. The pages come in as finished pictures, one at a
/// time, so only two are ever in memory.
actor RecapMovieWriter {
    nonisolated static let width = 1080
    nonisolated static let height = 1920
    nonisolated static let framesPerSecond: Int32 = 30
    /// The dissolve between two pages.
    nonisolated static let dissolveFrames = 8

    nonisolated enum Failure: LocalizedError {
        case encoding

        var errorDescription: String? { "The video could not be made. Try again." }
    }

    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let pool: CVPixelBufferPool
    private var index: Int64 = 0
    private var previous: CGImage?

    init(url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Self.width, AVVideoHeightKey: Self.height
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Self.width, kCVPixelBufferHeightKey as String: Self.height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        guard writer.canAdd(input) else { throw Failure.encoding }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.encoding }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else {
            writer.cancelWriting()
            throw Failure.encoding
        }
        self.writer = writer
        self.input = input
        self.adaptor = adaptor
        self.pool = pool
    }

    /// Holds `page` for `seconds`, dissolving in from the page before.
    func append(_ page: CGImage, seconds: Double) async throws {
        let count = max(1, Int(seconds * Double(Self.framesPerSecond)))
        let dissolve = previous == nil ? 0 : min(Self.dissolveFrames, count / 3)
        let clock = ContinuousClock()
        for step in 0..<count {
            let deadline = clock.now.advanced(by: .seconds(10))
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, clock.now < deadline else { throw writer.error ?? Failure.encoding }
                try await Task.sleep(for: .milliseconds(8))
            }
            try Task.checkCancellation()
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                throw Failure.encoding
            }
            let blend = step < dissolve ? Double(step + 1) / Double(dissolve + 1) : 1
            guard Self.draw(page, over: step < dissolve ? previous : nil, blend: blend, in: buffer),
                  adaptor.append(buffer, withPresentationTime: CMTime(value: index, timescale: Self.framesPerSecond))
            else { throw writer.error ?? Failure.encoding }
            index += 1
        }
        previous = page
    }

    func finish() async throws {
        writer.endSession(atSourceTime: CMTime(value: index, timescale: Self.framesPerSecond))
        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        guard writer.status == .completed else { throw writer.error ?? Failure.encoding }
    }

    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
    }

    private nonisolated static func draw(_ image: CGImage, over previous: CGImage?, blend: Double,
                                         in buffer: CVPixelBuffer) -> Bool {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return false }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if let previous {
            context.draw(previous, in: bounds)
            // Smoothstep, so the dissolve eases in and out.
            context.setAlpha(blend * blend * (3 - 2 * blend))
        }
        context.draw(image, in: bounds)
        return true
    }
}
