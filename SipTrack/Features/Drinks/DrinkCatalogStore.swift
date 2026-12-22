import Foundation
import Observation

/// Where the person's own drinks are kept on this phone.
@MainActor
protocol DrinkTypeStorage: AnyObject {
    func saveCustomDrinkTypes(_ types: [DrinkType])
}

extension DataStore: DrinkTypeStorage {}

/// The drink catalog: the presets with the person's own drinks and edits, saving and deleting
/// them, the account's copy coming down, and the lookup that fills the drink form in. Built and
/// loaded by `AppLifecycle`.
@MainActor
@Observable
final class DrinkCatalogStore {
    /// The person's own drinks, and the presets they edited.
    var customDrinkTypes: [DrinkType] = []
    var allDrinkTypes: [DrinkType] { DrinkType.mergedWith(custom: customDrinkTypes) }

    /// A drink saved or deleted here, on its way to the account; and the form filled in, for
    /// its haptic. Connected by `AppLifecycle`.
    @ObservationIgnored var onSave: (DrinkType) -> Void = { _ in }
    @ObservationIgnored var onDelete: (String) -> Void = { _ in }
    @ObservationIgnored var onFilled: () -> Void = {}
    /// A drink's volume or strength is about to change, or the drink to go: the drinks already
    /// logged with it keep the dose they were logged with (`NightOperations.keepDose`), or the
    /// BAC of those nights would change with it. Connected by `AppLifecycle`.
    @ObservationIgnored var beforeDoseChange: (DrinkType) -> Void = { _ in }

    @ObservationIgnored private let storage: any DrinkTypeStorage
    @ObservationIgnored private let lookupService: any DrinkLookupService

    init(storage: any DrinkTypeStorage, lookup: any DrinkLookupService) {
        self.storage = storage
        self.lookupService = lookup
    }

    /// A new drink is added; an edited one keeps its place.
    func save(_ type: DrinkType) {
        if let old = allDrinkTypes.first(where: { $0.id == type.id }),
           old.defaultVolumeMl != type.defaultVolumeMl || old.defaultAbv != type.defaultAbv {
            beforeDoseChange(old)
        }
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
        if let old = allDrinkTypes.first(where: { $0.id == id }) { beforeDoseChange(old) }
        customDrinkTypes.removeAll { $0.id == id }
        storage.saveCustomDrinkTypes(customDrinkTypes)
        onDelete(id)
    }

    /// The account's list replaces this phone's, presets first so the person's own edits win
    /// in `allDrinkTypes`. An empty one changes nothing. A drink of this phone's that the list
    /// lacks stays while a logged drink uses it (`inUse`): made offline, it may not have
    /// reached the account yet, and without it those drinks would count for nothing.
    func mergeCloud(_ cloud: [DrinkType], inUse: Set<String> = []) {
        guard !cloud.isEmpty else { return }
        let cloudIds = Set(cloud.map(\.id))
        let kept = customDrinkTypes.filter { !cloudIds.contains($0.id) && inUse.contains($0.id) }
        customDrinkTypes = cloud.sorted { $0.isPreset && !$1.isPreset } + kept
        storage.saveCustomDrinkTypes(customDrinkTypes)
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
