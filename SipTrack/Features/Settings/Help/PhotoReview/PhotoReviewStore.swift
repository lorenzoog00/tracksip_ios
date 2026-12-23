import Foundation
import Observation

/// The admin's list of library photos awaiting review, and what each row is doing.
@MainActor
@Observable
final class PhotoReviewStore {
    /// Newest first, as the server sends them.
    private(set) var items: [PendingPhoto] = []
    /// False until the first answer, so the screen shows a spinner, not "Nothing to review".
    private(set) var hasLoaded = false
    private(set) var loadError: String?
    /// The action running on each row, by item id. A row takes no other until it returns.
    private(set) var running: [String: PhotoReviewAction] = [:]
    /// The last failed action's message on each row, by item id.
    private(set) var rowErrors: [String: String] = [:]

    private let service: PhotoReviewService

    init(service: PhotoReviewService) {
        self.service = service
    }

    func load() async {
        do {
            items = try await service.pendingPhotos()
            loadError = nil
        } catch {
            // Leaving the screen mid-refresh cancels the request; that is not an error.
            guard !Task.isCancelled else { return }
            loadError = error.message
        }
        hasLoaded = true
    }

    /// Approve and reject take the row away on success. Regenerate keeps it, with the new
    /// photo or the "failed" badge.
    func review(_ id: String, _ action: PhotoReviewAction) async {
        guard running[id] == nil else { return }
        running[id] = action
        rowErrors[id] = nil
        defer { running[id] = nil }
        do {
            if let regeneration = try await service.review(id: id, action: action) {
                items = items.map { $0.id == id ? $0.updated(with: regeneration) : $0 }
            } else {
                items.removeAll { $0.id == id }
            }
        } catch {
            rowErrors[id] = error.message
        }
    }
}

extension PhotoReviewFailure {
    /// What the screen says. A refusal from the admin check is explained; anything else
    /// keeps the callable's own message.
    var message: String {
        switch self {
        case .notAdmin: String(localized: "This account is not on the server's admin list (ADMIN_UIDS).")
        case .itemGone: String(localized: "This item no longer exists. Pull to refresh.")
        case .other(let message): message
        }
    }
}
