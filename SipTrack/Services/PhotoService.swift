import Foundation
import FirebaseFirestore

/// The backend of the photo feed, behind `FeedStore`: the posting callables of
/// `PhotoUploading`, and a listener on one night's photos. The app's is
/// `FirebasePhotoService`, set by `AppContainer`; a test hands in its own.
@MainActor
protocol PhotoService: PhotoUploading {
    /// The newest `limit` photos of one shared night, newest first, as they change.
    /// `.ended` when the night can't be read (it just expired, or isn't visible to me).
    func watchPhotos(owner: String, startedAt: Int64, limit: Int,
                     _ update: @escaping (ListenerUpdate<[PhotoPost]>) -> Void) -> ListenerWatch
}

/// `PhotoService` over `night_photos/{owner}/nights/{startedAt}/photos` and the callables
/// of `FirebasePhotoUploader`.
struct FirebasePhotoService: PhotoService {
    private let uploader = FirebasePhotoUploader()

    func post(_ payload: PostPayload) async throws -> PhotoPost? {
        try await uploader.post(payload)
    }

    func delete(startedAt: Int64, photoId: String) async throws {
        try await uploader.delete(startedAt: startedAt, photoId: photoId)
    }

    func stored(startedAt: Int64, photoId: String) async throws -> PhotoPost? {
        try await uploader.stored(startedAt: startedAt, photoId: photoId)
    }

    func watchPhotos(owner: String, startedAt: Int64, limit: Int,
                     _ update: @escaping (ListenerUpdate<[PhotoPost]>) -> Void) -> ListenerWatch {
        let registration = Firestore.firestore().collection("night_photos").document(owner)
            .collection("nights").document(String(startedAt))
            .collection("photos")
            .order(by: "taken_at", descending: true)
            .limit(to: limit)
            .addSnapshotListener { snap, error in
                guard error == nil, let snap else {
                    update(.ended)
                    return
                }
                update(.value(snap.documents.compactMap { doc in
                    PhotoPost.parse(FirestoreValues.decoded(doc.data()), id: doc.documentID, owner: owner, startedAt: startedAt)
                }))
            }
        return ListenerWatch { registration.remove() }
    }
}

/// No backend: posts fail, and no night ever answers. What a `FeedStore` uses until
/// `AppContainer` sets the real one, so a preview or a test never reaches Firebase.
struct NoPhotoService: PhotoService {
    func post(_ payload: PostPayload) async throws -> PhotoPost? {
        throw CancellationError()
    }

    func delete(startedAt: Int64, photoId: String) async throws {
        throw CancellationError()
    }

    func stored(startedAt: Int64, photoId: String) async throws -> PhotoPost? {
        nil
    }

    func watchPhotos(owner: String, startedAt: Int64, limit: Int,
                     _ update: @escaping (ListenerUpdate<[PhotoPost]>) -> Void) -> ListenerWatch {
        ListenerWatch()
    }
}
