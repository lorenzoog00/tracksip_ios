import SwiftUI

/// The ¡Salud! moment's host: holds the friend's photo thread while it is up, so its button
/// puts my 🍻 there (never taking one back) and knows when it already is.
struct CheersCover: View {
    let pair: CheersPair

    @Environment(\.socialServices) private var services
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store: NightThreadStore
    @State private var holdsStore = false

    init(pair: CheersPair, myUid: String) {
        self.pair = pair
        _store = ObservedObject(wrappedValue: NightThreadStore.store(for: pair.friend.threadKey, myUid: myUid))
    }

    var body: some View {
        CheersScreen(pair: pair, cheered: store.myReaction == PhotoDoubleTap.reaction,
                     onCheers: cheers, onContinue: { dismiss() })
            .preferredColorScheme(.dark)
            .onAppear {
                services.haptic(.success)
                if !holdsStore {
                    store.hold()
                    holdsStore = true
                }
            }
            .onDisappear {
                if holdsStore {
                    store.release()
                    holdsStore = false
                }
            }
    }

    private func cheers() {
        services.haptic(.light)
        guard store.myReaction != PhotoDoubleTap.reaction else { return }
        Task { await store.react(PhotoDoubleTap.reaction) }
    }
}
