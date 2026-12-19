import Foundation
import Observation

/// Where the person's own drinks are kept on this phone.
@MainActor
protocol DrinkTypeStorage: AnyObject {
    func saveCustomDrinkTypes(_ types: [DrinkType])
}

extension DataStore: DrinkTypeStorage {}

/// The drink catalog: the presets with the person's own drinks and edits, saving and deleting
/// them, the account's copy coming down, and the lookup that fills the drink form in. Moved out
/// of `AppState`, which still loads it and forwards it for the screens that read it there.
@MainActor
@Observable
final class DrinkCatalogStore {
    /// The person's own drinks, and the presets they edited.
    var customDrinkTypes: [DrinkType] = []
    var allDrinkTypes: [DrinkType] { DrinkType.mergedWith(custom: customDrinkTypes) }

    /// A drink saved or deleted here, on its way to the account; and the form filled in, for
    /// its haptic. Connected by `AppState`.
    @ObservationIgnored var onSave: (DrinkType) -> Void = { _ in }
    @ObservationIgnored var onDelete: (String) -> Void = { _ in }
    @ObservationIgnored var onFilled: () -> Void = {}

    @ObservationIgnored private let storage: any DrinkTypeStorage
    @ObservationIgnored private let lookupService: any DrinkLookupService

    init(storage: any DrinkTypeStorage, lookup: any DrinkLookupService) {
        self.storage = storage
        self.lookupService = lookup
    }

    /// A new drink is added; an edited one keeps its place.
    func save(_ type: DrinkType) {
        var types = customDrinkTypes
        if let idx = types.firstIndex(where: { $0.id == type.id }) {
            types[idx] = type
        } else {
            types.append(type)
        }
        customDrinkTypes = types
        storage.saveCustomDrinkTypes(types)
        onSave(type)
    }

    func delete(_ id: String) {
        customDrinkTypes.removeAll { $0.id == id }
        storage.saveCustomDrinkTypes(customDrinkTypes)
        onDelete(id)
    }

    /// The account's list replaces this phone's, presets first so the person's own edits win
    /// in `allDrinkTypes`. An empty one changes nothing.
    func mergeCloud(_ cloud: [DrinkType]) {
        let cloudTypes = cloud.sorted { $0.isPreset && !$1.isPreset }
        if !cloudTypes.isEmpty {
            customDrinkTypes = cloudTypes
            storage.saveCustomDrinkTypes(customDrinkTypes)
        }
    }

    // MARK: - Filling the form in

    /// A drink already in the catalog that the text plainly names: copied for free.
    func localMatch(for query: String) -> DrinkType? {
        DrinkLookup.localMatch(for: query, in: allDrinkTypes)
    }

    /// Asks the model. Spends one of the month's lookups.
    func lookup(_ query: String) async throws -> (result: DrinkLookupResult, remaining: Int?) {
        try await lookupService.lookupDrink(query: query)
    }
}
