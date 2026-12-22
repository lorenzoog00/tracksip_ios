import SwiftUI

/// A night's video (`ReelMaker`), played and shared. A full-screen cover from the story and the
/// Summary; pushed on Nights from its morning notification, where it covers the bars itself.
struct ReelScreen: View {
    let eventId: String
    var pushed = false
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
            .toolbar(pushed ? .hidden : .automatic, for: .navigationBar)
            .hidesAppTabBar(active: pushed)
            // Leaving the app stops the work; coming back starts it again.
            .task(id: scenePhase == .active ? attempt : -1) {
                if scenePhase == .active { await make() }
            }
            .sheet(isPresented: $sharing) {
                if case .ready(let url) = state { ShareSheet(items: [url]) }
            }
    }

    private func make() async {
        state = .making(poster: nil, progress: 0)
        let maker = ReelMaker(stories: stories, load: NightPhotoStore.exportData(for:), show: { update in
            // Only while it is being made: a late report never covers what came after.
            if case .making = state { state = update }
        }, made: { playHaptic(.exportDone) })
        let review = nights.events.first { $0.id == eventId }.map { nights.nightReview(for: $0) }
        if let end = await maker.make(eventId: eventId, review: review) { state = end }
    }
}
