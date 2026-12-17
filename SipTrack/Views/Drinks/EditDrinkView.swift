import SwiftUI

/// Connects the drink form to app state: holds what is typed, runs the lookup that fills it
/// in, and saves the drink.
struct EditDrinkView: View {
    let existing: DrinkType?
    private let highlightsCalories: Bool
    private let onSave: (DrinkType) -> Void
    @EnvironmentObject var appState: AppState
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
                isNew: existing == nil, showsCalories: appState.showsCalories,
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
        if let match = DrinkLookup.localMatch(for: lookupQuery, in: appState.allDrinkTypes) {
            let quantity = DrinkLookup.leadingCount(in: lookupQuery)
            apply(DrinkLookup.result(from: match, quantity: quantity), copiedFrom: match.name)
            return
        }
        lookupState = .loading
        Task { @MainActor in
            do {
                let (result, remaining) = try await FirebaseManager.shared.lookupDrink(query: lookupQuery)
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
        Haptics.shared.play(.success)
    }

    private func save() {
        let type = values.drinkType(id: existing?.id ?? generateId(), isPreset: existing?.isPreset ?? false)
        appState.saveDrinkType(type)
        onSave(type)
        dismiss()
    }
}
