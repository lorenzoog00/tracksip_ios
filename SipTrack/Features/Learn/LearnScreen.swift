import SwiftUI

/// The Alcohol & BAC guide, from Settings and from the night's glass. It reads no state: it
/// hands `LearnContent` the guide the app ships.
struct LearnScreen: View {
    var body: some View {
        ScrollView {
            LearnContent(model: .guide)
        }
        .background(DSColor.background)
        .navigationTitle("Alcohol & BAC guide")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The old name, still written by the Settings rebuild (pull request 175). Delete it once that
/// pull request lands and calls `LearnScreen`.
typealias LearnView = LearnScreen
