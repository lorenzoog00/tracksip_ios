import Foundation

/// Why a review call failed, read from the callable's status so the screen can say what to do.
nonisolated enum PhotoReviewFailure: Error, Equatable {
    /// This account is not on the server's `ADMIN_UIDS` (`permission-denied`).
    case notAdmin
    /// The item was reviewed or removed since the list was read (`not-found`).
    case itemGone
    /// Anything else, with the callable's own message.
    case other(String)

    init(_ error: Error) {
        let status = ((error as NSError).userInfo[FirebaseManager.callableStatusKey] as? String)?
            .uppercased().replacingOccurrences(of: "-", with: "_")
        switch status {
        case "PERMISSION_DENIED": self = .notAdmin
        case "NOT_FOUND": self = .itemGone
        default: self = .other(error.localizedDescription)
        }
    }
}

/// The admin's review of new recovery library photos, behind `PhotoReviewStore`. The app's is
/// `FirebasePhotoReviewService`; a test hands in its own.
@MainActor
protocol PhotoReviewService {
    /// Library items whose photo awaits review, newest first.
    func pendingPhotos() async throws(PhotoReviewFailure) -> [PendingPhoto]
    /// Approves, rejects or regenerates one item's photo. A regeneration answers with the
    /// photo it left (or its failure); approve and reject take the item off the list and
    /// answer nil.
    func review(id: String, action: PhotoReviewAction) async throws(PhotoReviewFailure) -> PhotoRegeneration?
}

/// `PhotoReviewService` over the `listPendingPhotos` and `reviewPhoto` callables.
struct FirebasePhotoReviewService: PhotoReviewService {
    func pendingPhotos() async throws(PhotoReviewFailure) -> [PendingPhoto] {
        do {
            return try await FirebaseManager.shared.listPendingPhotos()
        } catch {
            throw PhotoReviewFailure(error)
        }
    }

    func review(id: String, action: PhotoReviewAction) async throws(PhotoReviewFailure) -> PhotoRegeneration? {
        do {
            return try await FirebaseManager.shared.reviewPhoto(id: id, action: action)
        } catch {
            throw PhotoReviewFailure(error)
        }
    }
}
