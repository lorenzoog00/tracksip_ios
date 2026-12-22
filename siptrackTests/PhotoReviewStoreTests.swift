import Foundation
import Testing
@testable import siptrack

/// `PhotoReviewStore` over a scripted service: what the list holds after loading, after each
/// action, and after a failure.
@MainActor
struct PhotoReviewStoreTests {
    /// Answers from what the test sets, and records the calls it got.
    private final class ScriptedService: PhotoReviewService {
        var pending: Result<[PendingPhoto], PhotoReviewFailure> = .success([])
        var answer: Result<PhotoRegeneration?, PhotoReviewFailure> = .success(nil)
        private(set) var reviews: [(id: String, action: PhotoReviewAction)] = []
        /// When set, a review waits for `release()`, as a slow regeneration does.
        var holdsReviews = false
        private var held: CheckedContinuation<Void, Never>?

        func release() {
            held?.resume()
            held = nil
        }

        func pendingPhotos() async throws(PhotoReviewFailure) -> [PendingPhoto] {
            try pending.get()
        }

        func review(id: String, action: PhotoReviewAction) async throws(PhotoReviewFailure) -> PhotoRegeneration? {
            reviews.append((id, action))
            if holdsReviews {
                await withCheckedContinuation { held = $0 }
            }
            return try answer.get()
        }
    }

    private func photo(_ id: String) -> PendingPhoto {
        PendingPhoto(id: id, name: id, kind: "breakfast", countries: ["MX"],
                     photoUrl: URL(string: "https://example.com/\(id).jpg"), photoStatus: .ready)
    }

    private func loadedStore(_ service: ScriptedService, items: [String] = ["a", "b"]) async -> PhotoReviewStore {
        service.pending = .success(items.map { photo($0) })
        let store = PhotoReviewStore(service: service)
        await store.load()
        return store
    }

    @Test func loadingKeepsTheServersOrder() async {
        let store = await loadedStore(ScriptedService(), items: ["new", "old"])
        #expect(store.hasLoaded)
        #expect(store.items.map(\.id) == ["new", "old"])
        #expect(store.loadError == nil)
    }

    @Test func aFailedLoadSaysWhyAndARetryClearsIt() async {
        let service = ScriptedService()
        service.pending = .failure(.notAdmin)
        let store = PhotoReviewStore(service: service)
        await store.load()
        #expect(store.hasLoaded)
        #expect(store.loadError == PhotoReviewFailure.notAdmin.message)

        service.pending = .success([photo("a")])
        await store.load()
        #expect(store.loadError == nil)
        #expect(store.items.map(\.id) == ["a"])
    }

    @Test func approvingOrRejectingTakesTheRowAway() async {
        let service = ScriptedService()
        let store = await loadedStore(service)
        await store.review("a", .approve)
        #expect(store.items.map(\.id) == ["b"])
        await store.review("b", .reject)
        #expect(store.items.isEmpty)
        #expect(service.reviews.map(\.action) == [.approve, .reject])
        #expect(store.running.isEmpty)
    }

    @Test func aRegenerationKeepsTheRowInPlaceWithWhatItLeft() async {
        let service = ScriptedService()
        let store = await loadedStore(service)
        service.answer = .success(PhotoRegeneration(photoStatus: .failed, photoUrl: nil))
        await store.review("a", .regenerate)
        #expect(store.items.map(\.id) == ["a", "b"])
        #expect(store.items[0].photoStatus == .failed)
        #expect(store.items[0].photoUrl == nil)
    }

    @Test func aFailedActionKeepsTheRowAndSaysWhyOnIt() async {
        let service = ScriptedService()
        let store = await loadedStore(service)
        service.answer = .failure(.itemGone)
        await store.review("a", .approve)
        #expect(store.items.map(\.id) == ["a", "b"])
        #expect(store.rowErrors == ["a": PhotoReviewFailure.itemGone.message])
        #expect(store.running.isEmpty)

        service.answer = .success(nil)
        await store.review("a", .reject)
        #expect(store.rowErrors.isEmpty)
    }

    @Test func aRowTakesOneActionAtATime() async {
        let service = ScriptedService()
        let store = await loadedStore(service)
        service.holdsReviews = true
        let regeneration = Task { await store.review("a", .regenerate) }
        while store.running["a"] == nil { await Task.yield() }

        await store.review("a", .approve)
        #expect(service.reviews.map(\.action) == [.regenerate])
        #expect(store.running == ["a": .regenerate])

        service.release()
        await regeneration.value
        #expect(store.running.isEmpty)
    }
}
