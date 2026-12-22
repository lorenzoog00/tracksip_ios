import Foundation
import Testing
@testable import siptrack

/// A preset's name is kept in English and shown in the app's language, so a Spanish phone
/// reads "Cerveza" while the account, the other devices and the AI keep "Beer". These run with
/// the app in English: they pin what is stored and sent, which is the same in every language.
@MainActor
struct DrinkPresetNameTests {
    private func vodkaEntry() -> DrinkEntry {
        DrinkEntry(id: "e1", eventId: "night", drinkTypeId: "vodka", timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                   quantity: 1, comment: nil, volumeOverrideMl: nil, abvOverride: nil)
    }

    private func preset(_ id: String) throws -> DrinkType {
        try #require(DrinkType.presets.first { $0.id == id })
    }

    @Test func anEditedPresetSavedUnderItsShownNameKeepsItsEnglishName() throws {
        let files = FakeCatalogFiles()
        let store = DrinkCatalogStore(storage: files, lookup: FakeDrinkLookup())
        var beer = try #require(DrinkType.mergedWith(custom: []).first { $0.id == "beer" })
        beer.defaultAbv = 4.5
        store.save(beer)
        #expect(files.drinkTypes.first?.name == "Beer")
        #expect(files.drinkTypes.first?.defaultAbv == 4.5)
    }

    @Test func aRenamedPresetKeepsThePersonsName() throws {
        let files = FakeCatalogFiles()
        let store = DrinkCatalogStore(storage: files, lookup: FakeDrinkLookup())
        var beer = try preset("beer")
        beer.name = "Chela de la casa"
        store.save(beer)
        #expect(files.drinkTypes.first?.name == "Chela de la casa")
        #expect(store.allDrinkTypes.first { $0.id == "beer" }?.name == "Chela de la casa")
    }

    @Test func theAIIsSentThePresetsEnglishNameWhateverItIsShownAs() throws {
        var shown = try preset("vodka")
        shown.name = "Vodka, as shown in another language"
        let dose = ReportAlcoholDose(entries: [vodkaEntry()], drinkTypes: [shown])
        let groups = try #require(dose.fields()["drinks"] as? [[String: Any]])
        #expect(groups.first?["name"] as? String == "Vodka")
    }

    @Test func aCustomDrinkIsSentUnderItsOwnName() throws {
        var own = try preset("vodka")
        own.isPreset = false
        own.name = "Mi mezcal"
        let dose = ReportAlcoholDose(entries: [vodkaEntry()], drinkTypes: [own])
        let groups = try #require(dose.fields()["drinks"] as? [[String: Any]])
        #expect(groups.first?["name"] as? String == "Mi mezcal")
    }
}
