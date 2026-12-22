import SwiftUI

/// What takes the place of the sections while the search field holds a query.
struct FriendsSearchResults: View {
    private let state: FindFriendsStore.SearchState
    private let handlers: FriendsRowHandlers

    init(state: FindFriendsStore.SearchState, handlers: FriendsRowHandlers) {
        self.state = state
        self.handlers = handlers
    }

    var body: some View {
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
                    PersonRow(person, handlers: handlers)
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
