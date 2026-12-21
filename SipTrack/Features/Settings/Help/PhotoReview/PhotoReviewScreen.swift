import SwiftUI

/// Help → Review photos, the hidden admin screen: recovery library items whose photo awaits
/// review, newest first, with Approve, Reject and Regenerate. Help shows its row only to
/// `AdminAccess.uids`; the server checks its own admin list on every call.
struct PhotoReviewScreen: View {
    @State private var store: PhotoReviewStore

    init(service: PhotoReviewService) {
        _store = State(initialValue: PhotoReviewStore(service: service))
    }

    var body: some View {
        ScrollView {
            PhotoReviewContent(model: model) { id, action in
                Task { await store.review(id, action) }
            }
        }
        .background(DSColor.background)
        .navigationTitle("Review photos")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.load() }
        .task {
            guard !store.hasLoaded else { return }
            await store.load()
        }
    }

    private var model: PhotoReviewContent.Model {
        PhotoReviewContent.Model(
            isLoading: !store.hasLoaded, loadError: store.loadError,
            rows: store.items.map { PhotoReviewRow(item: $0, running: store.running[$0.id], error: store.rowErrors[$0.id]) })
    }
}
