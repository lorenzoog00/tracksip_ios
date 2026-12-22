import SwiftUI
import UIKit

/// The recap as a video to send: each photo with its strip, held with a slow push in, then
/// the night in numbers, with no chart. Made on demand when Share is tapped, into a temporary
/// file. `ReelPlan` says what each frame shows; this draws its plates once, from the recap's
/// own pieces, and `ReelEncoder` writes them.
@MainActor
enum RecapVideo {
    /// Writes the video and returns its file. `progress` goes from 0 to 1.
    static func make(_ model: MorningRecapContent.Model,
                     loadPhoto: (String, CGSize) -> AsyncStream<UIImage> = NightPhotoStore.thumbnail(for:size:),
                     progress: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> URL {
        let plan = ReelPlan(photos: model.photos.count)
        // Drawing the plates is the first fifth of the work, writing the frames the rest.
        var plates: [ReelPlan.Plate: Data] = [:]
        for (done, plate) in plan.plates.enumerated() {
            try Task.checkCancellation()
            var image: UIImage?
            if case .photo(let i) = plate {
                for await loaded in loadPhoto(model.photos[i].id, ReelPlan.canvas) { image = loaded }
            }
            guard let data = render(RecapVideoPlate(model: model, plate: plate, image: image), opaque: plate.isOpaque)
            else { throw ReelError.encoding }
            plates[plate] = data
            progress(0.2 * Double(done + 1) / Double(plan.plates.count))
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName(title: model.title))
        do {
            try await ReelEncoder.encode(plan, plates: plates, to: url) { done in
                Task { @MainActor in progress(0.2 + 0.8 * done) }
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        progress(1)
        return url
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
    /// Makes the recap's video when `request` is set, with a progress cover that can cancel
    /// it, then opens the share sheet with the file.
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
    @State private var progress = 0.0
    @State private var made: MadeVideo?
    /// The file last made, deleted when its share sheet closes or another is made.
    @State private var kept: URL?
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .overlay {
                if request != nil { making }
            }
            .task(id: request?.id) {
                guard let request else { return }
                discardVideo()
                progress = 0
                do {
                    let url = try await RecapVideo.make(request.model) { progress = $0 }
                    kept = url
                    made = MadeVideo(url: url)
                } catch is CancellationError {
                } catch {
                    failure = error.localizedDescription
                }
                if self.request?.id == request.id { self.request = nil }
            }
            .sheet(item: $made, onDismiss: discardVideo) { ShareSheet(items: [$0.url]) }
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

    private var making: some View {
        VStack(spacing: DSSpacing.m) {
            Text("Making your video")
                .dsText(.headline, color: DSColor.textPrimary)
            ProgressView(value: progress)
                .tint(DSColor.accent)
            Button("Cancel") { request = nil }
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
