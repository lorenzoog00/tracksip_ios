import CoreGraphics
import CryptoKit
import Foundation

/// A night's video as numbers: its beats, their length, and what each frame shows. All the
/// motion is here, pure and tested; `ReelPlateRenderer` draws the plates, `ReelEncoder` lays
/// them on each frame.
nonisolated struct ReelPlan: Sendable {
    /// A picture frames are made of. An opaque one fills the canvas and is added to what is
    /// under it, so two crossing photos sum to one; the others lie on top.
    enum Plate: Hashable, Sendable {
        /// `backdrop` is the best photo blurred, behind the figure and the end card.
        case photo(String), overlay(Int), backdrop, figureNumber(Int), spine, dot, end

        var isOpaque: Bool { self == .backdrop || photo != nil }
        var photo: String? { if case .photo(let id) = self { id } else { nil } }
    }

    /// A plate in a frame: its opacity, its scale about its centre, how far it moved from its
    /// `frame(of:)`, and how much of it shows from the left.
    struct Layer: Equatable, Sendable {
        let plate: Plate
        var opacity = 1.0, scale = 1.0, dx = 0.0, dy = 0.0, reveal = 1.0
    }

    struct Beat: Sendable {
        enum Kind: Sendable { case hook, photo, figure, end }
        let kind: Kind, assetId: String, time: Date, bac: Double
        var frames: Int
        /// The BAC rose 0.02 or more since the beat before: it starts zoomed in, as the story's
        /// haptic marks a rise (`HapticSpec.storyAdvance`).
        var punch = false, startFrame = 0
    }

    static let fps = 30, maxPhotos = 8, cutFrames = 9, numberSteps = 6
    static let hookSeconds = 1.2, figureSeconds = 2.0, endSeconds = 2.6
    static let slam = 1.18, kenBurns = 1.06, punch = 1.08, drift = 10.0
    /// The picture in points, 1080×1920 at `scale`; its words stay inside `DSSize.Reel.margins`,
    /// clear of what Instagram lays over a Reel, and the curve sits on the bottom one, its dot
    /// inside them too. The curve keeps `spineLine` clear of `spineFrame`'s bottom.
    static let canvas = CGSize(width: 360, height: 640), scale = 3.0
    static let spineFrame = CGRect(x: 24, y: 366, width: 269, height: 42), spineLine = 3.0, dotSize = 14.0
    /// How far the words rise into place; their plate reaches that far above the top, so its
    /// gradient still covers it.
    static let rise = 24.0
    /// What the figure beat counts up to and the end card shows (`figure`).
    static let figureLabel = "Mean BAC"

    let beats: [Beat]
    let frameCount: Int
    let fingerprint: String
    let figure: Double
    /// The dot on the curve in each frame of the hook and the photos, in `spineFrame`.
    let spineTrack: [CGPoint]

    /// Nil for a night without photos on this phone.
    @MainActor init?(story: NightStory, captions: [String: String]) {
        guard let best = story.bestPhoto else { return nil }
        let review = story.review
        let picked = Self.spread(story.moments.compactMap(\.asset).filter { !$0.isVideo }, keeping: best)
        // With few photos the hook's own would show twice.
        let shown = picked.count <= 3 ? picked.filter { $0.id != best.id } : picked
        let peak = review.peak.flatMap { $0.bac > 0 ? $0 : nil }
        figure = review.meanBAC
        var beats = [Beat(kind: .hook, assetId: best.id, time: best.timestamp, bac: review.bac(at: best.timestamp),
                          frames: Self.frames((shown.isEmpty ? 2 : 1) * Self.hookSeconds))]
        // Shorter toward the peak, as the night speeds up.
        let weights = shown.map { photo in
            peak.map { photo.timestamp < $0.date ? 1 - 0.3 * review.bac(at: photo.timestamp) / $0.bac : 1 } ?? 1
        }
        let seconds = min(2.2, max(0.9, 9 / Double(max(1, shown.count)))) * Double(shown.count)
        for (photo, weight) in zip(shown, weights) {
            let bac = review.bac(at: photo.timestamp)
            beats.append(Beat(kind: .photo, assetId: photo.id, time: photo.timestamp, bac: bac,
                              frames: max(27, Self.frames(seconds * weight / weights.reduce(0, +))),
                              punch: bac - beats[beats.count - 1].bac >= 0.02))
        }
        if figure > 0 {
            beats.append(Beat(kind: .figure, assetId: best.id, time: review.end, bac: figure, frames: Self.frames(Self.figureSeconds)))
        }
        beats.append(Beat(kind: .end, assetId: best.id, time: review.end, bac: 0, frames: Self.frames(Self.endSeconds)))
        var start = 0
        for index in beats.indices {
            beats[index].startFrame = start
            start += beats[index].frames
        }
        self.beats = beats
        frameCount = start
        // Everything a frame shows: the words, the stages, the curve, the end card's numbers.
        let numbers: [Double] = [review.event.startTime.timeIntervalSince1970, review.end.timeIntervalSince1970,
                                 Double(review.drinkCount), Double(story.moments.count { $0.asset != nil })]
        let words: [String] = picked.map { "\($0.id)=\(captions[$0.id] ?? "")" } + [review.event.displayName]
        let inputs: [String] = words + numbers.map { "\($0)" } + (beats.map(\.bac) + review.timeline.map(\.bac)).map { BACFormat.percent($0) }
        fingerprint = "reel-2 " + SHA256.hash(data: Data(inputs.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
        // The hook runs from the night's start to the first photo, each photo to the next, the
        // last to the night's end.
        let path = review.path, spun = beats.filter { $0.kind == .hook || $0.kind == .photo }
        let times = [path.start] + spun.dropFirst().map(\.time) + [path.end]
        spineTrack = review.timeline.isEmpty ? [] : zip(spun, zip(times, times.dropFirst())).flatMap { beat, span in
            (1...beat.frames).map { frame in
                let time = span.0.addingTimeInterval(span.1.timeIntervalSince(span.0) * Double(frame) / Double(beat.frames))
                return path.point(at: time, bac: review.bac(at: time), in: Self.spineCurve, yMax: path.yMax(ceiling: nil))
            }
        }
    }

    /// Where the curve is drawn inside `spineFrame`.
    static var spineCurve: CGSize { CGSize(width: spineFrame.width, height: spineFrame.height - spineLine) }

    /// Every plate the frames use, to draw each once.
    var plates: Set<Plate> { Set((0..<frameCount).flatMap { layers(atFrame: $0).map(\.plate) }) }

    /// Where a plate lies before it moves, in points. A photo's plate is its own file: it fills this.
    static func frame(of plate: Plate) -> CGRect {
        switch plate {
        case .spine: spineFrame
        case .dot: CGRect(x: spineFrame.minX - dotSize / 2, y: spineFrame.minY - dotSize / 2, width: dotSize, height: dotSize)
        case .overlay: CGRect(x: 0, y: -rise, width: canvas.width, height: canvas.height + rise)
        default: CGRect(origin: .zero, size: canvas)
        }
    }

    /// What frame `frame` shows, bottom first. Every cut crossfades but the one into the figure,
    /// which goes through black.
    func layers(atFrame frame: Int) -> [Layer] {
        guard frame < frameCount, let index = beats.lastIndex(where: { $0.startFrame <= frame }) else { return [] }
        let local = frame - beats[index].startFrame
        let mix = index > 0 && beats[index].kind != .figure ? Self.smooth(min(1, Double(local + 1) / Double(Self.cutFrames))) : 1
        var layers = (mix < 1 ? self.layers(of: index - 1, at: beats[index - 1].frames + local, fade: 1 - mix) : [])
            + self.layers(of: index, at: local, fade: mix)
        if frame < spineTrack.count {
            let tip = spineTrack[frame]
            layers += [Layer(plate: .spine, reveal: tip.x / Self.spineFrame.width), Layer(plate: .dot, dx: tip.x, dy: tip.y)]
        }
        return layers
    }

    private func layers(of index: Int, at local: Int, fade: Double) -> [Layer] {
        let beat = beats[index]
        let seconds = Double(local) / Double(Self.fps), progress = Double(local) / Double(beat.frames)
        // Over a cut the photos cross; the words go out first, then come in.
        let words = max(0, 2 * fade - 1)
        switch beat.kind {
        case .hook:
            // Slams in, then pushes slowly; the date and the night's name are there from frame 0,
            // the cover Instagram and Photos show, and rise into place.
            let title = Self.easeOut(Double(local) / 14)
            return [Layer(plate: .photo(beat.assetId), opacity: fade,
                          scale: (Self.slam + (1 - Self.slam) * Self.easeOut(seconds / 0.25)) * (1 + 0.04 * min(1, progress))),
                    Layer(plate: .overlay(index), opacity: words, dy: Self.rise * (1 - title))]
        case .photo:
            let punch = beat.punch ? 1 + (Self.punch - 1) * (1 - Self.easeOut(seconds / 0.2)) : 1
            return [Layer(plate: .photo(beat.assetId), opacity: fade, scale: (1 + (Self.kenBurns - 1) * progress) * punch,
                          dx: (index.isMultiple(of: 2) ? 1 : -1) * Self.drift * progress),
                    Layer(plate: .overlay(index), opacity: words, dy: Self.rise / 2 * (1 - Self.easeOut(Double(local) / Double(Self.cutFrames))))]
        case .figure:
            guard local >= 2 else { return [] }
            let count = Self.easeOut(Double(local - 2) / 18)
            return [Layer(plate: .backdrop, opacity: fade * min(1, Double(local - 1) / 6)),
                    Layer(plate: .figureNumber(min(Self.numberSteps - 1, Int(count * Double(Self.numberSteps)))),
                          opacity: fade, scale: 1.1 - 0.1 * count)]
        case .end:
            return [Layer(plate: .backdrop, opacity: fade),
                    Layer(plate: .end, opacity: fade, scale: 1 + 0.04 * (1 - Self.easeOut(seconds / 0.6)))]
        }
    }

    /// At most `maxPhotos`, spread evenly through the night, `kept` always among them.
    @MainActor private static func spread(_ photos: [StoryAsset], keeping kept: StoryAsset) -> [StoryAsset] {
        guard photos.count > maxPhotos else { return photos }
        var picked = (0..<maxPhotos).map { Int((Double($0) * Double(photos.count - 1) / Double(maxPhotos - 1)).rounded()) }
        if let must = photos.firstIndex(where: { $0.id == kept.id }), !picked.contains(must),
           let nearest = picked.indices.min(by: { abs(picked[$0] - must) < abs(picked[$1] - must) }) {
            picked[nearest] = must
        }
        return picked.map { photos[$0] }
    }

    private static func frames(_ seconds: Double) -> Int { Int((seconds * Double(fps)).rounded()) }
    private static func easeOut(_ x: Double) -> Double { 1 - pow(1 - min(1, max(0, x)), 2) }
    private static func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
}
