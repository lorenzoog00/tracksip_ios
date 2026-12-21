import Foundation

/// Who sees the hidden Review photos screen in Help. Hiding the row is a
/// convenience only: the review callables check the server's `ADMIN_UIDS`
/// on every call and refuse anyone else with `permission-denied`.
enum AdminAccess {
    /// The owner's Firebase uid (the same uid as the server's `ADMIN_UIDS`).
    static let uids: Set<String> = ["zmlidDcLE4VZnnE99d3m5diCEIJ2"]

    /// Whether this signed-in user gets the Review photos row.
    static func canReviewPhotos(uid: String?, admins: Set<String> = AdminAccess.uids) -> Bool {
        guard let uid, !uid.isEmpty else { return false }
        return admins.contains(uid)
    }
}

/// What the admin can do to a pending library photo (`reviewPhoto`'s `action`).
enum PhotoReviewAction: String, CaseIterable {
    case approve, reject, regenerate
}

/// Where a library item's photo stands, as the server names it in `photoStatus`.
enum PendingPhotoStatus: String {
    case ready, generating, failed
    /// Not generated: the day's cap on new photos was reached.
    case capped
    /// A status this build does not know, or none.
    case unknown

    init(serverValue: Any?) {
        self = (serverValue as? String).flatMap(Self.init(rawValue:)) ?? .unknown
    }
}

/// One recovery library item whose photo awaits review, as
/// `listPendingPhotos` returns it.
struct PendingPhoto: Identifiable, Equatable {
    let id: String
    let name: String
    /// "breakfast" or "activity".
    let kind: String
    /// Country codes, or "*" for everywhere.
    let countries: [String]
    var photoUrl: URL?
    var photoStatus: PendingPhotoStatus

    var isActivity: Bool { kind == "activity" }

    /// Only a ready photo can be approved. An approved item without one would
    /// go live, unreviewed, the day a later run gives it a photo.
    var canBeApproved: Bool {
        photoStatus == .ready && photoUrl != nil
    }

    /// The row after a regeneration: the item stays pending, with its new
    /// photo, or with the "failed" status when no photo came.
    func updated(with regeneration: PhotoRegeneration) -> PendingPhoto {
        var copy = self
        copy.photoStatus = regeneration.photoStatus
        copy.photoUrl = regeneration.photoUrl
        return copy
    }
}

extension PendingPhoto {
    /// Reads one row of `{items: [...]}`. Nil without an id, since the review
    /// call needs one.
    init?(row: [String: Any]) {
        guard let id = row["id"] as? String, !id.isEmpty else { return nil }
        self.id = id
        let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = name.isEmpty ? id : name
        kind = row["kind"] as? String ?? ""
        countries = row["countries"] as? [String] ?? []
        photoUrl = photoURL(row["photoUrl"])
        photoStatus = PendingPhotoStatus(serverValue: row["photoStatus"])
    }

    /// `listPendingPhotos`' answer, in the server's order (newest first).
    static func list(from result: [String: Any]) -> [PendingPhoto] {
        (result["items"] as? [[String: Any]] ?? []).compactMap { PendingPhoto(row: $0) }
    }
}

/// What a regeneration left behind: `reviewPhoto`'s answer to `regenerate`,
/// `{ok, photoStatus, photoUrl}`. A failed photo is reported, not thrown.
struct PhotoRegeneration: Equatable {
    let photoStatus: PendingPhotoStatus
    let photoUrl: URL?
}

extension PhotoRegeneration {
    /// An answer that names no status counts as a failure, so the row says so
    /// rather than claiming a photo that may not exist.
    init(result: [String: Any]) {
        let status = result["photoStatus"] as? String ?? ""
        photoStatus = status.isEmpty ? .failed : PendingPhotoStatus(serverValue: status)
        photoUrl = photoURL(result["photoUrl"])
    }
}

/// A photo URL from the server, which sends `null` when there is none.
private func photoURL(_ value: Any?) -> URL? {
    guard let text = value as? String, !text.isEmpty else { return nil }
    return URL(string: text)
}
