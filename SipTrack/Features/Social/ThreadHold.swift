import SwiftUI

extension View {
    /// Keeps `store` listening while this view is on screen (`ThreadStore.hold()`), and lets it
    /// go when the view leaves or shows another photo's store.
    func holdsThread(_ store: ThreadStore) -> some View {
        modifier(ThreadHold(store: store))
    }
}

private struct ThreadHold: ViewModifier {
    let store: ThreadStore
    /// The store this view holds, released when it leaves the screen.
    @State private var held: ThreadStore?

    func body(content: Content) -> some View {
        content
            .onAppear(perform: hold)
            .onDisappear {
                held?.release()
                held = nil
            }
            .onChange(of: store.key) { _, _ in hold() }
    }

    private func hold() {
        guard held !== store else { return }
        held?.release()
        store.hold()
        held = store
    }
}
