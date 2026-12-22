import SwiftUI

/// A night's video, made on this phone from its photos, or the saved one while nothing it shows
/// changed; then played and shared. From the story, the Summary and the morning notification.
struct ReelScreen: View {
    let eventId: String
    @Environment(NightStore.self) private var nights
    @Environment(NightStoryStore.self) private var stories
    @Environment(\.playHaptic) private var playHaptic
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var state = ReelContent.State.making(poster: nil, progress: 0)
    @State private var attempt = 0
    @State private var sharing = false

    var body: some View {
        ReelContent(state: state, actions: .init(share: { sharing = true }, retry: { attempt += 1 }, close: { dismiss() }))
            .toolbar(.hidden, for: .navigationBar)
            .hidesAppTabBar()
            // Leaving the app stops the work; coming back starts it again.
            .task(id: scenePhase == .active ? attempt : -1) {
                if scenePhase == .active { await make() }
            }
            .sheet(isPresented: $sharing) {
                if case .ready(let url) = state { ShareSheet(items: [url]) }
            }
    }

    private func make() async {
        guard let event = nights.events.first(where: { $0.id == eventId }) else {
            return state = .empty("This night isn't on this phone anymore.")
        }
        let saved = stories.state(of: eventId)
        let story = NightStory(review: nights.nightReview(for: event), assets: stories.assets(of: eventId), state: saved)
        guard let plan = ReelPlan(story: story, captions: saved.captions) else {
            return state = .empty("No photos from this night on this phone.")
        }
        if let video = stories.savedVideo(of: eventId), saved.videoKey == plan.fingerprint { return state = .ready(video) }
        state = .making(poster: await NightPhotoStore.exportImage(for: plan.beats[0].assetId), progress: 0)
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("Tracksip-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            guard let made = try await ReelPlateRenderer.make(story: story, captions: saved.captions, load: NightPhotoStore.exportImage(for:),
                                                              progress: { show(0.4 * $0) }) else { throw ReelError.noPhotos }
            try await ReelEncoder.encode(made.plan, plates: made.plates, to: temporary) { done in
                Task { @MainActor in show(0.4 + 0.6 * done) }
            }
            let video = try stories.saveVideo(from: temporary, of: eventId)
            var kept = stories.state(of: eventId)
            kept.videoKey = plan.fingerprint
            stories.save(kept, of: eventId)
            playHaptic(.exportDone)
            state = .ready(video)
        } catch {
            if !(error is CancellationError) { state = .failed(error.localizedDescription) }
        }
    }

    /// Only while it is being made: a late report never covers what came after.
    private func show(_ progress: Double) {
        if case .making(let poster, _) = state { state = .making(poster: poster, progress: progress) }
    }
}
