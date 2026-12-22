import SwiftUI
import UIKit

/// The recap as a video to send: each photo with its strip, then the night in numbers, with
/// no chart. Made on demand when Share is tapped, into a temporary file.
@MainActor
enum RecapVideo {
    /// A page of the video in points; drawn at 3× it is 1080 × 1920.
    static let pageSize = CGSize(width: 360, height: 640)
    static let photoSeconds = 2.2
    static let summarySeconds = 3.0

    /// Writes the video and returns its file. `progress` goes from 0 to 1.
    static func make(_ model: MorningRecapContent.Model,
                     loadPhoto: (String, CGSize) -> AsyncStream<UIImage> = NightPhotoStore.thumbnail(for:size:),
                     progress: (Double) -> Void = { _ in }) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Tracksip \(model.title).mp4")
        var finished = false
        defer { if !finished { try? FileManager.default.removeItem(at: folder) } }

        let writer = try RecapMovieWriter(url: url)
        let pages = model.pages
        do {
            for (done, page) in pages.enumerated() {
                try Task.checkCancellation()
                var image: UIImage?
                if case .photo(let i) = page {
                    for await loaded in loadPhoto(model.photos[i].id, pageSize) { image = loaded }
                }
                try Task.checkCancellation()
                guard let still = render(RecapVideoPage(model: model, page: page, image: image)) else {
                    throw RecapMovieWriter.Failure.encoding
                }
                try await writer.append(still, seconds: page == .summary ? summarySeconds : photoSeconds)
                progress(Double(done + 1) / Double(pages.count + 1))
            }
            try await writer.finish()
            progress(1)
            finished = true
            return url
        } catch {
            await writer.cancel()
            throw error
        }
    }

    static func render(_ page: RecapVideoPage) -> CGImage? {
        let renderer = ImageRenderer(content: page
            .frame(width: pageSize.width, height: pageSize.height)
            .environment(\.dynamicTypeSize, .large)
            .environment(\.colorScheme, .dark))
        renderer.scale = CGFloat(RecapMovieWriter.width) / pageSize.width
        renderer.isOpaque = true
        return renderer.cgImage
    }
}

/// One page of the video: what the recap shows, without its buttons.
struct RecapVideoPage: View {
    let model: MorningRecapContent.Model
    let page: MorningRecapContent.Page
    let image: UIImage?

    var body: some View {
        ZStack {
            DSColor.background
            if let image { RecapBackdrop(image: image) }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    if case .photo = page { RecapHeading(title: model.title, date: model.heading.date) }
                    Spacer(minLength: 0)
                    Text("tracksip")
                        .dsText(.caption, color: DSColor.textSecondary)
                }
                Spacer(minLength: DSSpacing.l)
                switch page {
                case .photo(let i): RecapPhotoStrip(photo: model.photos[i])
                case .summary: summary
                }
            }
            .padding(DSSpacing.l)
        }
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
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .overlay {
                if request != nil { making }
            }
            .task(id: request?.id) {
                guard let request else { return }
                progress = 0
                do {
                    let url = try await RecapVideo.make(request.model) { progress = $0 }
                    made = MadeVideo(url: url)
                } catch is CancellationError {
                } catch {
                    failure = error.localizedDescription
                }
                if self.request?.id == request.id { self.request = nil }
            }
            .sheet(item: $made) { ShareSheet(items: [$0.url]) }
            .alert("Couldn't make the video", isPresented: Binding(get: { failure != nil },
                                                                   set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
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
