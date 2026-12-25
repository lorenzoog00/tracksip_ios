import SwiftUI

/// The Drinks screen: the catalog and its favourites, and what the rows open (the drink form,
/// the Delete or Reset question). The favourites and the calories switch are the profile's.
struct DrinksScreen: View {
    var highlightsCalories = false
    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(ProfileStore.self) private var profile
    @Environment(SettingsEnvironment.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic
    @State private var editingDrink: DrinkType? = nil
    @State private var showCreate = false
    @State private var filter: DrinkFilter = .all
    @State private var deleteConfirm: DrinkType? = nil

    var body: some View {
        DrinksContent(
            rows: DrinkRowItem.rows(catalog.allDrinkTypes, filter: filter,
                                    favorites: Set(profile.userProfile.favoriteDrinkIds),
                                    showsCalories: profile.showsCalories),
            filter: $filter,
            highlightsCalories: highlightsCalories,
            actions: DrinksActions(
                edit: { id in editingDrink = drink(id) },
                favorite: { id in
                    playHaptic(.selection)
                    withAnimation(rowChange) { profile.toggleFavorite(id: id) }
                },
                delete: { deleteConfirm = drink($0) },
                create: { showCreate = true }
            )
        )
        .sheet(item: $editingDrink) { DrinkFormScreen(existing: $0, highlightsCalories: highlightsCalories) }
        .sheet(isPresented: $showCreate) { DrinkFormScreen(existing: nil, highlightsCalories: highlightsCalories) }
        // Asked once the long-press menu that offered Delete has gone.
        .onChange(of: deleteConfirm?.id) { _, id in
            guard id != nil, let drink = deleteConfirm else { return }
            deleteConfirm = nil
            confirmDelete(drink)
        }
    }

    /// A row leaving the list; at once under Reduce Motion. The heart fades by itself.
    private var rowChange: Animation? { reduceMotion ? nil : DSMotion.settle }

    private func drink(_ id: String) -> DrinkType? {
        catalog.allDrinkTypes.first { $0.id == id }
    }

    private func confirmDelete(_ drink: DrinkType) {
        let resetting = drink.isPreset
        settings.showNotice(Notice(
            icon: resetting ? "arrow.counterclockwise" : "trash.fill",
            tone: .danger,
            title: resetting ? String(localized: "Reset \(drink.name)?") : String(localized: "Delete \(drink.name)?"),
            message: resetting
                ? String(localized: "Your changes to this preset go back to the original.")
                : String(localized: "It comes off your list. Nights you already logged keep it."),
            actions: [
                NoticeAction(resetting ? String(localized: "Reset to default") : String(localized: "Delete"), kind: .destructive) {
                    withAnimation(rowChange) { catalog.delete(drink.id) }
                },
                NoticeAction(String(localized: "Cancel"), kind: .quiet)
            ]
        ))
    }
}

/// The drink form: holds what is typed, runs the lookup that fills it in, and saves the drink.
/// Calories show as the profile's switch says.
struct DrinkFormScreen: View {
    let existing: DrinkType?
    private let highlightsCalories: Bool
    private let onSave: (DrinkType) -> Void
    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(ProfileStore.self) private var profile
    @Environment(\.dismiss) private var dismiss

    @State private var values: DrinkFormValues
    @State private var lookupQuery: String
    @State private var lookupState = DrinkLookupStatus.idle
    @State private var lookupNote: String?
    @State private var lookupsLeft: Int?

    init(
        existing: DrinkType?, highlightsCalories: Bool = false,
        suggestedName: String = "", onSave: @escaping (DrinkType) -> Void = { _ in }
    ) {
        self.existing = existing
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
                isNew: existing == nil, showsCalories: profile.showsCalories,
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
