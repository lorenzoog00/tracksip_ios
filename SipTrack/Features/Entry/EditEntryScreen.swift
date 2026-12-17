import SwiftUI

/// The sheet that edits one logged drink. It reads the drink's type and its night from the
/// app's state for `EditEntryContent`, keeps the draft, and saves it.
struct EditEntryScreen: View {
    let entry: DrinkEntry
    /// Shows a Delete button that closes the sheet and runs this.
    var onDelete: (() -> Void)? = nil
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var draft: EditEntryContent.Draft

    init(entry: DrinkEntry, onDelete: (() -> Void)? = nil) {
        self.entry = entry
        self.onDelete = onDelete
        _draft = State(initialValue: EditEntryContent.Draft(entry))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                EditEntryContent(model: model, draft: $draft, actions: actions)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(DSColor.background)
            .navigationTitle("Edit drink")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private var model: EditEntryContent.Model {
        let drink = appState.allDrinkTypes.first { $0.id == entry.drinkTypeId }
        // From the night's start until now, widened to hold the time it already has.
        let start = appState.events.first { $0.id == entry.eventId }?.startTime ?? entry.timestamp
        return EditEntryContent.Model(
            drinkName: drink?.name ?? "Drink",
            systemImage: drink?.sfSymbol ?? "wineglass",
            sizes: drink?.servingSizeOptions ?? [],
            defaultVolumeMl: drink?.defaultVolumeMl ?? 0,
            volumePrompt: drink.map { "\(Int($0.defaultVolumeMl))" } ?? "355",
            abvPrompt: drink.map { String(format: "%.1f", $0.defaultAbv) } ?? "5.0",
            timeRange: min(start, entry.timestamp)...max(Date(), entry.timestamp),
            canDelete: onDelete != nil)
    }

    private var actions: EditEntryContent.Actions {
        EditEntryContent.Actions(
            save: {
                guard draft.isValid else { return }
                appState.updateEntry(draft.applied(to: entry, sizes: model.sizes))
                dismiss()
            },
            delete: {
                dismiss()
                onDelete?()
            })
    }
}

/// The old name, still written by `ActiveEventView`, which the night-in-progress rebuild is
/// changing. Delete it once that pull request lands and calls `EditEntryScreen`.
typealias EditEntryView = EditEntryScreen
