import SwiftUI
import Testing
@testable import siptrack

/// Draws the sheet that edits a logged drink, at the default text size and at AX3, into
/// `edit-entry/after/` of the `screenshots` artifact, beside `before/`.
@Suite(.serialized)
@MainActor
struct EditEntryScreenshotTests {
    private static let entry = DrinkEntry(id: "shot-ipa", eventId: "shot-edit", drinkTypeId: "ipa",
                                          timestamp: Date(), quantity: 2, comment: "Strong pour")

    @Test func rendersEveryState() async throws {
        var pint = EditEntryContent.Draft(Self.entry)
        pint.volume = "473"
        var wrong = EditEntryContent.Draft(Self.entry)
        wrong.abv = "140"
        try await ScreenshotRig.shoot([
            ("typical", AnyView(EditEntryContent(model: .sample, draft: .constant(EditEntryContent.Draft(Self.entry))))),
            ("pint", AnyView(EditEntryContent(model: .sample, draft: .constant(pint)))),
            ("invalid", AnyView(EditEntryContent(model: .sample, draft: .constant(wrong)))),
        ], into: "edit-entry/after")
    }

    @Test func aPourMatchingASizeTakesItsName() {
        var draft = EditEntryContent.Draft(Self.entry)
        draft.volume = "473"
        let saved = draft.applied(to: Self.entry, sizes: EditEntryContent.Model.sample.sizes)
        #expect(saved.volumeOverrideMl == 473)
        #expect(saved.servingSizeLabel == "Pint")
        #expect(saved.comment == "Strong pour")
    }

    @Test func emptyFieldsKeepTheDrinksOwnAndBadOnesBlockSaving() {
        var draft = EditEntryContent.Draft(Self.entry)
        #expect(draft.isValid)
        let saved = draft.applied(to: Self.entry, sizes: [])
        #expect(saved.volumeOverrideMl == nil && saved.abvOverride == nil)
        draft.abv = "0"
        #expect(!draft.isValid)
        draft.abv = "12.5"
        draft.volume = "2001"
        #expect(!draft.isValid)
    }
}
