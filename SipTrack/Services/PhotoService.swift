import Foundation
import FirebaseFirestore

/// Why a photo could not be read.
nonisolated enum PhotoServiceError: Error, Equatable {
    /// The rules denied it: no longer a friend's photo, or a block either way.
    case notVisible
}

/// The backend of the photo feed, behind `FeedStore`: the posting callables of
/// `PhotoUploading`, and a listener on one night's photos. The app's is
/// `FirebasePhotoService`, set by `AppContainer`; a test hands in its own.
@MainActor
protocol PhotoService: PhotoUploading {
    /// The newest `limit` photos of one shared night, newest first, as they change.
    /// `.ended` when the night can't be read (it just expired, or isn't visible to me).
    func watchPhotos(owner: String, startedAt: Int64, limit: Int,
                     _ update: @escaping (ListenerUpdate<[PhotoPost]>) -> Void) -> ListenerWatch
    /// One photo of a shared night, read once: nil when it doesn't exist, isn't a post, or
    /// its ids can't name a doc. Throws `PhotoServiceError.notVisible` when the read is
    /// denied, and any other error (offline, a timeout) as it came.
    func photo(owner: String, startedAt: Int64, photoId: String) async throws -> PhotoPost?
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
        let registration = photos(owner: owner, startedAt: startedAt)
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

    func photo(owner: String, startedAt: Int64, photoId: String) async throws -> PhotoPost? {
        // An empty id or one with a "/" would name another path, and the SDK traps on that.
        let segments = [owner, photoId]
        guard segments.allSatisfy({ !$0.isEmpty && !$0.contains("/") }) else { return nil }
        do {
            let snap = try await photos(owner: owner, startedAt: startedAt).document(photoId).getDocument()
            return snap.data().flatMap {
                PhotoPost.parse(FirestoreValues.decoded($0), id: photoId, owner: owner, startedAt: startedAt)
            }
        } catch let error as NSError
            where error.domain == FirestoreErrorDomain
               && error.code == FirestoreErrorCode.permissionDenied.rawValue {
            throw PhotoServiceError.notVisible
        }
    }

    private func photos(owner: String, startedAt: Int64) -> CollectionReference {
        Firestore.firestore().collection("night_photos").document(owner)
            .collection("nights").document(String(startedAt))
            .collection("photos")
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

    func photo(owner: String, startedAt: Int64, photoId: String) async throws -> PhotoPost? {
        nil
    }
}
