import UIKit

/// Makes a night's video on this phone, or finds the saved one while nothing it shows changed
/// (`ReelPlan.fingerprint`, kept as `NightStoryState.videoKey`).
@MainActor
struct ReelMaker {
    let stories: NightStoryStore
    /// A photo's file (`NightPhotoStore.exportData`), nil when it cannot be read.
    let load: (String) async -> Data?
    /// The video while it is made: its first photo and how far along. A report can come after
    /// `make` returned.
    let show: (ReelContent.State) -> Void
    /// A new video was made and kept.
    var made: () -> Void = {}

    /// What the screen ends on: the video, why there is none, or why it failed. Nil when the
    /// work was cancelled; then nothing is kept.
    func make(eventId: String, review: NightReview?) async -> ReelContent.State? {
        guard let review else { return .empty("This night isn't on this phone anymore.") }
        let saved = stories.state(of: eventId)
        let story = NightStory(review: review, assets: stories.assets(of: eventId), state: saved)
        guard let plan = ReelPlan(story: story, captions: saved.captions) else { return .empty("No photos from this night on this phone.") }
        if let video = stories.savedVideo(of: eventId), saved.videoKey == plan.fingerprint { return .ready(video) }
        let poster = await ReelPlateRenderer.image(load(plan.beats[0].assetId))
        show(.making(poster: poster, progress: 0))
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("Tracksip-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            guard let drawn = try await ReelPlateRenderer.make(story: story, captions: saved.captions, load: load,
                                                               progress: { show(.making(poster: poster, progress: 0.4 * $0)) })
            else { throw ReelError.noPhotos }
            try await ReelEncoder.encode(drawn.plan, plates: drawn.plates, to: temporary) { done in
                Task { @MainActor in show(.making(poster: poster, progress: 0.4 + 0.6 * done)) }
            }
            let video = try stories.saveVideo(from: temporary, of: eventId)
            var kept = stories.state(of: eventId)
            kept.videoKey = plan.fingerprint
            stories.save(kept, of: eventId)
            made()
            return .ready(video)
        } catch {
            return error is CancellationError ? nil : .failed(error.localizedDescription)
        }
    }
}
