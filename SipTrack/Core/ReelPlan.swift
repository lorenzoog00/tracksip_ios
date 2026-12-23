import CoreGraphics
import Foundation

/// The recap's video as numbers: what each frame shows, for `ReelEncoder`. Each photo is held
/// with a slow push in, then the night in numbers; every cut crossfades. The pictures are the
/// recap's own pages (`RecapVideo`), so all that moves is here, pure and tested.
nonisolated struct ReelPlan: Sendable {
    /// A picture frames are made of. A photo and the numbers fill the canvas and are opaque:
    /// two crossing photos sum to one. A photo's words lie on top, so the push moves only it.
    enum Plate: Hashable, Sendable {
        case photo(Int), words(Int), summary

        var isOpaque: Bool { if case .words = self { false } else { true } }
    }

    /// A plate in a frame: its opacity, its scale about its centre, how far it moved, and how
    /// much of it shows from the left.
    struct Layer: Equatable, Sendable {
        let plate: Plate
        var opacity = 1.0, scale = 1.0, dx = 0.0, dy = 0.0, reveal = 1.0
    }

    /// The picture in points; drawn at `scale` it is 1080 × 1920.
    static let canvas = CGSize(width: 360, height: 640), scale = 3.0
    static let fps = 30, cutFrames = 9
    static let photoSeconds = 2.2, summarySeconds = 3.0
    /// How far a photo has pushed in by the end of its time.
    static let kenBurns = 1.06

    let photoCount: Int
    let frameCount: Int

    init(photos: Int) {
        photoCount = photos
        frameCount = photos * Self.photoFrames + Self.summaryFrames
    }

    static let photoFrames = Int((photoSeconds * Double(fps)).rounded())
    static let summaryFrames = Int((summarySeconds * Double(fps)).rounded())

    /// Every plate the frames use, to draw each once.
    var plates: [Plate] { (0..<photoCount).flatMap { [Plate.photo($0), .words($0)] } + [.summary] }

    /// Every plate fills the canvas.
    static func frame(of plate: Plate) -> CGRect { CGRect(origin: .zero, size: canvas) }

    /// What frame `frame` shows, bottom first: over a cut, the page before fades out as the
    /// next fades in.
    func layers(atFrame frame: Int) -> [Layer] {
        guard frame >= 0, frame < frameCount else { return [] }
        let beat = min(frame / Self.photoFrames, photoCount)
        let local = frame - beat * Self.photoFrames
        let mix = beat > 0 ? Self.smooth(min(1, Double(local + 1) / Double(Self.cutFrames))) : 1
        return (mix < 1 ? layers(of: beat - 1, at: Self.photoFrames + local, fade: 1 - mix) : [])
            + layers(of: beat, at: local, fade: mix)
    }

    private func layers(of beat: Int, at local: Int, fade: Double) -> [Layer] {
        guard beat < photoCount else { return [Layer(plate: .summary, opacity: fade)] }
        let push = 1 + (Self.kenBurns - 1) * Double(local) / Double(Self.photoFrames + Self.cutFrames)
        // Over a cut the photos cross; the words go out first, then come in.
        return [Layer(plate: .photo(beat), opacity: fade, scale: push),
                Layer(plate: .words(beat), opacity: max(0, 2 * fade - 1))]
    }

    private static func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
}
