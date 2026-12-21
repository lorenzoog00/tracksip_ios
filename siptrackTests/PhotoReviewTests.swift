import Foundation
import Testing
@testable import siptrack

/// The admin photo review screen's pure pieces: who sees the row, how the
/// callables' answers are read, and what a row shows and allows.
@MainActor
struct PhotoReviewTests {
    private func row(_ changes: [String: Any?] = [:]) -> [String: Any] {
        var all: [String: Any] = [
            "id": "chilaquiles-mx", "name": "Chilaquiles verdes", "kind": "breakfast",
            "countries": ["MX"], "photoUrl": "https://example.com/a.jpg", "photoStatus": "ready",
        ]
        for (key, value) in changes {
            if let value { all[key] = value } else { all.removeValue(forKey: key) }
        }
        return all
    }

    private func item(status: PendingPhotoStatus, url: String? = "https://example.com/a.jpg",
                      kind: String = "breakfast", countries: [String] = ["MX"]) -> PendingPhoto {
        PendingPhoto(id: "i", name: "Item", kind: kind, countries: countries,
                     photoUrl: url.flatMap { URL(string: $0) }, photoStatus: status)
    }

    // MARK: - Who sees the row

    @Test func onlyAListedUidSeesTheReviewRow() {
        let admins: Set<String> = ["owner-uid"]
        #expect(AdminAccess.canReviewPhotos(uid: "owner-uid", admins: admins))
        #expect(!AdminAccess.canReviewPhotos(uid: "someone-else", admins: admins))
        #expect(!AdminAccess.canReviewPhotos(uid: nil, admins: admins))
        #expect(!AdminAccess.canReviewPhotos(uid: "", admins: admins))
        #expect(!AdminAccess.canReviewPhotos(uid: "owner-uid", admins: []))
    }

    @Test func actionsAreTheServersStrings() {
        #expect(PhotoReviewAction.allCases.map(\.rawValue) == ["approve", "reject", "regenerate"])
    }

    // MARK: - listPendingPhotos

    @Test func pendingListIsReadInTheServersOrder() {
        let result: [String: Any] = ["items": [row(), row(["id": "walk", "name": "Slow walk", "kind": "activity",
                                                           "countries": ["*"]])]]
        let items = PendingPhoto.list(from: result)
        #expect(items.map(\.id) == ["chilaquiles-mx", "walk"])
        #expect(items[0] == PendingPhoto(id: "chilaquiles-mx", name: "Chilaquiles verdes", kind: "breakfast",
                                         countries: ["MX"], photoUrl: URL(string: "https://example.com/a.jpg"),
                                         photoStatus: .ready))
        #expect(items[1].kind == "activity")
        #expect(items[1].countries == ["*"])
    }

    @Test func aRowWithoutAnIdIsSkipped() {
        let result: [String: Any] = ["items": [row(["id": nil]), row(["id": ""]), row()]]
        #expect(PendingPhoto.list(from: result).map(\.id) == ["chilaquiles-mx"])
    }

    @Test func aNullPhotoAndMissingFieldsAreTolerated() {
        let parsed = PendingPhoto(row: row(["photoUrl": NSNull(), "name": nil, "countries": nil,
                                            "photoStatus": "generating"]))
        #expect(parsed?.photoUrl == nil)
        #expect(parsed?.name == "chilaquiles-mx")
        #expect(parsed?.countries.isEmpty == true)
        #expect(parsed?.photoStatus == .generating)
        #expect(PendingPhoto(row: row(["photoStatus": "new-status"]))?.photoStatus == .unknown)
        #expect(PendingPhoto(row: row(["photoUrl": ""]))?.photoUrl == nil)
    }

    @Test func aMissingOrMalformedListIsEmpty() {
        #expect(PendingPhoto.list(from: [:]).isEmpty)
        #expect(PendingPhoto.list(from: ["items": "nope"]).isEmpty)
    }

    // MARK: - reviewPhoto regenerate

    @Test func regenerationReadsTheNewPhoto() {
        let done = PhotoRegeneration(result: ["ok": true, "photoStatus": "ready",
                                              "photoUrl": "https://example.com/v2.jpg"])
        #expect(done == PhotoRegeneration(photoStatus: .ready, photoUrl: URL(string: "https://example.com/v2.jpg")))
    }

    @Test func aFailedRegenerationIsReportedNotThrown() {
        let failed = PhotoRegeneration(result: ["ok": true, "photoStatus": "failed", "photoUrl": NSNull()])
        #expect(failed == PhotoRegeneration(photoStatus: .failed, photoUrl: nil))
    }

    @Test func anAnswerWithoutAStatusCountsAsFailed() {
        #expect(PhotoRegeneration(result: ["ok": true]).photoStatus == .failed)
        #expect(PhotoRegeneration(result: ["ok": true, "photoStatus": ""]).photoStatus == .failed)
    }

    @Test func aRegeneratedRowKeepsItsPlaceWithTheNewPhotoOrTheFailure() {
        let before = item(status: .ready)
        let after = before.updated(with: PhotoRegeneration(photoStatus: .ready,
                                                           photoUrl: URL(string: "https://example.com/v2.jpg")))
        #expect(after.id == before.id)
        #expect(after.name == before.name)
        #expect(after.photoUrl == URL(string: "https://example.com/v2.jpg"))
        let failed = before.updated(with: PhotoRegeneration(photoStatus: .failed, photoUrl: nil))
        #expect(failed.photoStatus == .failed)
        #expect(PhotoReviewRow(item: failed).badge == .init(text: "Photo failed", isFailure: true))
    }

    // MARK: - What a row shows

    @Test func countryAndKindLine() {
        #expect(PhotoReviewRow.countryLabel(["MX"]) == "MX")
        #expect(PhotoReviewRow.countryLabel(["US", "MX"]) == "US, MX")
        #expect(PhotoReviewRow.countryLabel(["*"]) == "Everywhere")
        #expect(PhotoReviewRow.countryLabel([]) == "No country")
        #expect(PhotoReviewRow(item: item(status: .ready)).detail == "Breakfast · MX")
        #expect(PhotoReviewRow(item: item(status: .ready, kind: "activity", countries: ["*"])).detail
                == "Activity · Everywhere")
        #expect(PhotoReviewRow(item: item(status: .ready, kind: "")).detail == "Item · MX")
    }

    @Test func anActivityStandsInWithAWalkerAndAnythingElseWithCutlery() {
        #expect(PhotoReviewRow(item: item(status: .ready, kind: "activity")).placeholderSymbol == "figure.walk")
        #expect(PhotoReviewRow(item: item(status: .ready)).placeholderSymbol == "fork.knife")
    }

    @Test func badgeNamesEveryStateButAReadyPhoto() {
        #expect(PhotoReviewRow(item: item(status: .ready)).badge == nil)
        #expect(PhotoReviewRow(item: item(status: .ready, url: nil)).badge?.text == "No photo")
        #expect(PhotoReviewRow(item: item(status: .unknown, url: nil)).badge?.text == "No photo")
        #expect(PhotoReviewRow(item: item(status: .generating, url: nil)).badge?.text == "Generating")
        #expect(PhotoReviewRow(item: item(status: .failed)).badge == .init(text: "Photo failed", isFailure: true))
        #expect(PhotoReviewRow(item: item(status: .capped, url: nil)).badge?.text == "No photo · daily cap")
        #expect(PhotoReviewRow(item: item(status: .capped, url: nil)).badge?.isFailure == false)
    }

    @Test func onlyAReadyPhotoCanBeApproved() {
        #expect(item(status: .ready).canBeApproved)
        #expect(!item(status: .ready, url: nil).canBeApproved)
        #expect(!item(status: .failed).canBeApproved)
        #expect(!item(status: .generating).canBeApproved)
        #expect(!item(status: .capped, url: nil).canBeApproved)
    }

    // MARK: - Errors

    private func callableError(_ status: String?, message: String = "Admins only.") -> NSError {
        var info: [String: Any] = [NSLocalizedDescriptionKey: message]
        if let status { info[FirebaseManager.callableStatusKey] = status }
        return NSError(domain: "FirebaseManager", code: 403, userInfo: info)
    }

    @Test func aRefusalFromTheAdminCheckIsExplained() {
        #expect(PhotoReviewFailure(callableError("PERMISSION_DENIED")) == .notAdmin)
        #expect(PhotoReviewFailure(callableError("permission-denied")) == .notAdmin)
        #expect(PhotoReviewFailure.notAdmin.message
                == "This account is not on the server's admin list (ADMIN_UIDS).")
    }

    @Test func aGoneItemSaysSo() {
        #expect(PhotoReviewFailure(callableError("NOT_FOUND", message: "No such item.")) == .itemGone)
        #expect(PhotoReviewFailure.itemGone.message == "This item no longer exists. Pull to refresh.")
    }

    @Test func otherErrorsKeepTheirOwnMessage() {
        #expect(PhotoReviewFailure(callableError("INTERNAL", message: "Boom.")).message == "Boom.")
        #expect(PhotoReviewFailure(callableError(nil, message: "Server down.")).message == "Server down.")
    }
}
