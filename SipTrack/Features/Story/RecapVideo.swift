import SwiftUI
import UIKit

/// The recap as a video to send: each photo with its strip, held with a slow push in, then
/// the night in numbers, with no chart. Made on demand when Share is tapped, into a temporary
/// file. `ReelPlan` says what each frame shows; this draws its plates once, from the recap's
/// own pieces, and `ReelEncoder` writes them.
@MainActor
enum RecapVideo {
    /// At most this many photos, spread through the night: the video stays near 30 s, short
    /// enough for a story, and its plates few enough to draw quickly.
    static let maxPhotos = 12

    /// Writes the video and returns its file. `progress` goes from 0 to 1. A photo that
    /// can't be read is left out rather than shown as black.
    static func make(_ model: MorningRecapContent.Model,
                     loadPhoto: (String, CGSize) -> AsyncStream<UIImage> = NightPhotoStore.thumbnail(for:size:),
                     progress: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> URL {
        // Loading and drawing are the first fifth of the work, writing the frames the rest.
        var shown: [(photo: MorningRecapContent.Model.Photo, image: UIImage)] = []
        let picked = spread(model.photos, upTo: maxPhotos)
        for (done, photo) in picked.enumerated() {
            try Task.checkCancellation()
            var image: UIImage?
            for await loaded in loadPhoto(photo.id, ReelPlan.canvas) { image = loaded }
            if let image { shown.append((photo, image)) }
            progress(0.1 * Double(done + 1) / Double(max(1, picked.count)))
        }
        // A night with photos, none of which read: a video of the numbers alone is not its recap.
        if !picked.isEmpty, shown.isEmpty { throw ReelError.noPhotos }
        let video = MorningRecapContent.Model(
            title: model.title, heading: model.heading, photos: shown.map(\.photo), curve: model.curve,
            curveStart: model.curveStart, curveEnd: model.curveEnd, stats: model.stats, offersCheckIn: false)
        let plan = ReelPlan(photos: shown.count)
        var plates: [ReelPlan.Plate: Data] = [:]
        for (done, plate) in plan.plates.enumerated() {
            try Task.checkCancellation()
            let image: UIImage? = if case .photo(let i) = plate { shown[i].image } else { nil }
            guard let data = render(RecapVideoPlate(model: video, plate: plate, image: image), opaque: plate.isOpaque)
            else { throw ReelError.encoding }
            plates[plate] = data
            progress(0.1 + 0.1 * Double(done + 1) / Double(plan.plates.count))
            // Each plate is a full-screen draw: let the progress and Cancel answer between them.
            await Task.yield()
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName(title: model.title))
        let frames = plan.frameCount
        do {
            try await ReelEncoder.encode(plan, plates: plates, to: url) { done in
                // Every half second of video, not every frame.
                let frame = Int((done * Double(frames)).rounded())
                guard frame % (ReelPlan.fps / 2) == 0 else { return }
                Task { @MainActor in progress(0.2 + 0.8 * done) }
            }
            // A cancel that came as the writer was finishing: the video is not wanted.
            try Task.checkCancellation()
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        progress(1)
        return url
    }

    /// `limit` of `photos` spread evenly from the first to the last, in order.
    static func spread<T>(_ photos: [T], upTo limit: Int) -> [T] {
        guard photos.count > limit, limit > 1 else { return Array(photos.prefix(limit)) }
        return (0..<limit).map { photos[Int((Double($0) * Double(photos.count - 1) / Double(limit - 1)).rounded())] }
    }

    /// "Tracksip Friday Night.mp4": a title with a character a file name can't hold loses it.
    static func fileName(title: String) -> String {
        let kept = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters))
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return "Tracksip \(kept.isEmpty ? "night" : kept).mp4"
    }

    /// Deletes a made video and its folder, once it has been shared or another is made.
    static func discard(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// A plate as the encoder reads it: a JPEG when it fills the frame, a PNG when it lies on top.
    static func render(_ plate: RecapVideoPlate, opaque: Bool) -> Data? {
        let renderer = ImageRenderer(content: plate
            .frame(width: ReelPlan.canvas.width, height: ReelPlan.canvas.height)
            .environment(\.dynamicTypeSize, .large)
            .environment(\.colorScheme, .dark))
        renderer.scale = ReelPlan.scale
        renderer.isOpaque = opaque
        guard let image = renderer.uiImage else { return nil }
        return opaque ? image.jpegData(compressionQuality: 0.9) : image.pngData()
    }
}

/// One plate of the video: a photo, its words, or the night in numbers.
struct RecapVideoPlate: View {
    let model: MorningRecapContent.Model
    let plate: ReelPlan.Plate
    let image: UIImage?

    var body: some View {
        switch plate {
        case .photo:
            ZStack {
                DSColor.background
                if let image { RecapBackdrop(image: image) }
            }
        case .words(let i):
            page { RecapPhotoStrip(photo: model.photos[i]) }
        case .summary:
            page { summary }
                .background(DSColor.background)
        }
    }

    private func page(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                if plate != .summary { RecapHeading(title: model.title, date: model.heading.date) }
                Spacer(minLength: 0)
                Text("tracksip")
                    .dsText(.caption, color: DSColor.textSecondary)
            }
            Spacer(minLength: DSSpacing.l)
            content()
        }
        // Clear of what Instagram lays over a Reel; the recap's own pages don't need it.
        .padding(DSSize.Reel.margins)
        .foregroundStyle(DSColor.textPrimary)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: DSSpacing.l) {
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(model.heading.date)
                    .dsText(.footnote, color: DSColor.textSecondary)
                Text(model.title)
                    .dsText(.largeTitle, color: DSColor.textPrimary)
                Text(model.heading.line)
                    .dsText(.body, color: DSColor.textSecondary)
            }
            DSStatGrid {
                ForEach(model.stats.indices, id: \.self) { i in
                    let stat = model.stats[i]
                    DSStatCell(value: stat.value, label: stat.label, detail: stat.detail, tone: stat.tone)
                }
            }
        }
    }
}

extension View {
    /// Opens the video's editor when `request` is set, then makes the video with a progress
    /// cover that can cancel it, then opens the share sheet with the file.
    func sharesRecapVideo(_ request: Binding<RecapVideoRequest?>) -> some View {
        modifier(RecapVideoSharing(request: request))
    }
}

/// A tap on Share: the recap to make a video of.
struct RecapVideoRequest: Identifiable {
    let id = UUID()
    let model: MorningRecapContent.Model
}

private struct RecapVideoSharing: ViewModifier {
    @Binding var request: RecapVideoRequest?
    @Environment(NightStoryStore.self) private var stories
    /// The request the editor let through, being made.
    @State private var making: RecapVideoRequest?
    @State private var shots: [RecapEditShot] = []
    /// Kept while the screen is, so a second Share starts from the first one's edits.
    @State private var edits: [String: RecapShotEdit] = [:]
    @State private var progress = 0.0
    @State private var made: MadeVideo?
    /// The file last made, deleted when its share is done or another is made.
    @State private var kept: URL?
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .overlay {
                if making != nil { makingCover }
            }
            // The editor's photos go with it, so the next one never opens on them.
            .fullScreenCover(item: $request, onDismiss: { if making == nil { shots = [] } }) { request in
                RecapVideoEditor(shots: shots, edits: $edits, cancel: { self.request = nil }) {
                    making = request
                    self.request = nil
                }
            }
            .task(id: request?.id) {
                guard let request else { return }
                let picked = RecapVideo.spread(request.model.photos, upTo: RecapVideo.maxPhotos)
                shots = picked.map { RecapEditShot(id: $0.id) }
                for (i, photo) in picked.enumerated() {
                    let parts = await stories.parts(of: photo.id)
                    if shots.indices.contains(i), shots[i].id == photo.id { shots[i] = RecapEditShot(id: photo.id, parts: parts, isLoading: false) }
                }
            }
            .task(id: making?.id) {
                guard let request = making else { return }
                discardVideo()
                progress = 0
                let photos = await edited()
                shots = []
                do {
                    // An update that lands after this video is done or cancelled is not the next one's.
                    let url = try await RecapVideo.make(request.model, loadPhoto: { id, size in
                        guard let photo = photos[id] else { return NightPhotoStore.thumbnail(for: id, size: size) }
                        return AsyncStream { $0.yield(photo); $0.finish() }
                    }) { value in
                        if self.making?.id == request.id { progress = value }
                    }
                    kept = url
                    made = MadeVideo(url: url)
                } catch is CancellationError {
                } catch {
                    failure = error.localizedDescription
                }
                if self.making?.id == request.id { self.making = nil }
            }
            // The file goes once the share is done, not when the sheet closes: AirDrop or an
            // app may still be reading it then.
            .sheet(item: $made) { ShareSheet(items: [$0.url], onComplete: discardVideo) }
            .alert("Couldn't make the video", isPresented: Binding(get: { failure != nil },
                                                                   set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }

    private func discardVideo() {
        if let kept { RecapVideo.discard(kept) }
        kept = nil
    }

    /// The photos the editor changed, drawn off the main actor under the progress cover.
    private func edited() async -> [String: UIImage] {
        let changed = shots.compactMap { shot -> (String, RecapShotEdit, UIImage, UIImage)? in
            guard let parts = shot.parts, let edit = edits[shot.id], edit != RecapShotEdit() else { return nil }
            return (shot.id, edit, parts.main, parts.inset)
        }
        return await Task.detached(priority: .userInitiated) {
            Dictionary(uniqueKeysWithValues: changed.map { ($0.0, $0.1.image(main: $0.2, inset: $0.3)) })
        }.value
    }

    private var makingCover: some View {
        VStack(spacing: DSSpacing.m) {
            Text("Making your video")
                .dsText(.headline, color: DSColor.textPrimary)
            ProgressView(value: progress)
                .tint(DSColor.accent)
            Button("Cancel") { making = nil }
                .buttonStyle(.dsSecondary)
        }
        .padding(DSSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DSColor.background.opacity(0.9))
        .ignoresSafeArea()
    }
}

private struct MadeVideo: Identifiable {
    let id = UUID()
    let url: URL
}
