import SwiftUI

/// The Drinks screen: the catalog and its favourites, and what the rows open (the drink form,
/// the Delete or Reset question). The favourites and the calories switch come from
/// `DrinksView`, until the profile has a store of its own.
struct DrinksScreen: View {
    let favorites: Set<String>
    let showsCalories: Bool
    var highlightsCalories = false
    let onFavorite: (String) -> Void
    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(SettingsEnvironment.self) private var settings
    @State private var editingDrink: DrinkType? = nil
    @State private var showCreate = false
    @State private var filter: DrinkFilter = .all
    @State private var deleteConfirm: DrinkType? = nil

    var body: some View {
        DrinksContent(
            rows: DrinkRowItem.rows(catalog.allDrinkTypes, filter: filter, favorites: favorites,
                                    showsCalories: showsCalories),
            filter: $filter,
            highlightsCalories: highlightsCalories,
            actions: DrinksActions(
                edit: { id in editingDrink = drink(id) },
                favorite: onFavorite,
                delete: { deleteConfirm = drink($0) },
                create: { showCreate = true }
            )
        )
        .sheet(item: $editingDrink) { form($0) }
        .sheet(isPresented: $showCreate) { form(nil) }
        // Asked once the long-press menu that offered Delete has gone.
        .onChange(of: deleteConfirm?.id) { _, id in
            guard id != nil, let drink = deleteConfirm else { return }
            deleteConfirm = nil
            confirmDelete(drink)
        }
    }

    private func form(_ existing: DrinkType?) -> some View {
        DrinkFormScreen(existing: existing, showsCalories: showsCalories, highlightsCalories: highlightsCalories)
    }

    private func drink(_ id: String) -> DrinkType? {
        catalog.allDrinkTypes.first { $0.id == id }
    }

    private func confirmDelete(_ drink: DrinkType) {
        let resetting = drink.isPreset
        settings.showNotice(Notice(
            icon: resetting ? "arrow.counterclockwise" : "trash.fill",
            tone: .danger,
            title: resetting ? "Reset \(drink.name)?" : "Delete \(drink.name)?",
            message: resetting
                ? "Your changes to this preset go back to the original."
                : "It comes off your list. Nights you already logged keep it.",
            actions: [
                NoticeAction(resetting ? "Reset to default" : "Delete", kind: .destructive) {
                    catalog.delete(drink.id)
                },
                NoticeAction("Cancel", kind: .quiet)
            ]
        ))
    }
}

/// The drink form: holds what is typed, runs the lookup that fills it in, and saves the drink.
struct DrinkFormScreen: View {
    let existing: DrinkType?
    private let showsCalories: Bool
    private let highlightsCalories: Bool
    private let onSave: (DrinkType) -> Void
    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(\.dismiss) private var dismiss

    @State private var values: DrinkFormValues
    @State private var lookupQuery: String
    @State private var lookupState = DrinkLookupStatus.idle
    @State private var lookupNote: String?
    @State private var lookupsLeft: Int?

    init(
        existing: DrinkType?, showsCalories: Bool, highlightsCalories: Bool = false,
        suggestedName: String = "", onSave: @escaping (DrinkType) -> Void = { _ in }
    ) {
        self.existing = existing
        self.showsCalories = showsCalories
        self.highlightsCalories = highlightsCalories
        self.onSave = onSave
        _values = State(initialValue: DrinkFormValues(existing: existing, suggestedName: suggestedName))
        // Arriving from the picker's search, the name is already typed: it is the one thing
        // the user should not have to write twice.
        _lookupQuery = State(initialValue: existing == nil ? suggestedName : "")
    }

    var body: some View {
        NavigationStack {
            DrinkFormContent(
                values: $values, query: $lookupQuery, lookup: lookupState, note: lookupNote,
                isNew: existing == nil, showsCalories: showsCalories,
                highlightsCalories: highlightsCalories,
                onAutofill: autofill, onCancel: { dismiss() }, onSave: save
            )
        }
        .onChange(of: lookupQuery) { _, _ in
            if case .failed = lookupState { lookupState = .idle }
        }
    }

    private func autofill() {
        guard lookupState != .loading, (try? DrinkLookup.normalizedQuery(lookupQuery)) != nil else { return }
        // A drink the user already has costs nothing to copy, and the monthly allowance is
        // small enough that spending one on a repeat would be the worst use of it.
        if let match = catalog.localMatch(for: lookupQuery) {
            let quantity = DrinkLookup.leadingCount(in: lookupQuery)
            apply(DrinkLookup.result(from: match, quantity: quantity), copiedFrom: match.name)
            return
        }
        lookupState = .loading
        Task { @MainActor in
            do {
                let (result, remaining) = try await catalog.lookup(lookupQuery)
                lookupsLeft = remaining
                apply(result, copiedFrom: nil)
            } catch {
                lookupState = .failed(error.localizedDescription)
            }
        }
    }

    private func apply(_ result: DrinkLookupResult, copiedFrom: String?) {
        values.apply(result)
        lookupState = .idle
        lookupNote = DrinkFormValues.lookupNote(copiedFrom: copiedFrom, quantity: result.quantity,
                                                lookupsLeft: lookupsLeft)
        catalog.onFilled()
    }

    private func save() {
        let type = values.drinkType(id: existing?.id ?? generateId(), isPreset: existing?.isPreset ?? false)
        catalog.save(type)
        onSave(type)
        dismiss()
    }
}
