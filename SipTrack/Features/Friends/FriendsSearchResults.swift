import SwiftUI

/// What takes the place of the sections while the search field holds a query.
struct FriendsSearchResults: View {
    let state: FindFriendsStore.SearchState
    let handlers: FriendsRowHandlers

    private var listsPeople: Bool {
        if case .results = state { true } else { false }
    }

    var body: some View {
        VStack(spacing: 0) { answer }
            // Between the spinner, the people and the rest: the next letter's people keep
            // the same answer, so they swap at once.
            .animation(DSMotion.fade, value: [state == .searching, listsPeople])
    }

    @ViewBuilder
    private var answer: some View {
        switch state {
        case .idle:
            EmptyView()
        case .searching:
            ProgressView()
                .tint(DSColor.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, DSSpacing.xl)
                .accessibilityLabel("Searching")
        case .results(let people):
            DSListGroup {
                ForEach(people, id: \.uid) { person in
                    PersonRow(profile: person, handlers: handlers)
                }
            }
            .padding(.top, DSSpacing.s)
        case .empty(let query):
            DSEmptyState(title: String(localized: "No one found for \"\(query)\"."))
        case .failed(let message):
            DSEmptyState(title: String(localized: "Search failed"), message: message)
        }
    }
}
