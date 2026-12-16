import SwiftUI

/// "See all" of People you might know: every suggestion the server sent, at most twenty.
struct SuggestionsListScreen: View {
    @Environment(FindFriendsStore.self) private var find

    var body: some View {
        FriendsHost { snapshot, handlers in
            ScrollView {
                SuggestionsListContent(snapshot: snapshot, find: find, handlers: handlers)
            }
            .background(DSColor.background)
        }
        .navigationTitle("People you might know")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What the suggestions list draws, from values.
struct SuggestionsListContent: View {
    private let snapshot: FriendsSnapshot
    private let find: FindFriendsStore
    private let handlers: FriendsRowHandlers

    init(snapshot: FriendsSnapshot, find: FindFriendsStore, handlers: FriendsRowHandlers) {
        self.snapshot = snapshot
        self.find = find
        self.handlers = handlers
    }

    var body: some View {
        let matches = find.contactResult.map { FriendsLayout.contactMatches($0, snapshot: snapshot) } ?? []
        let suggested = FriendsLayout.suggestions(find.suggestions, snapshot: snapshot, contactMatches: matches)
        VStack(alignment: .leading, spacing: 0) {
            if suggested.isEmpty {
                DSEmptyState(title: "No one to suggest yet",
                             message: "When your friends add friends, people you might know show up here.")
            } else {
                DSListGroup {
                    ForEach(suggested) { suggestion in
                        PersonRow(suggestion.profile, detail: suggestion.subtitle, reason: suggestion.reason,
                                  handlers: handlers)
                    }
                }
            }
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.top, DSSpacing.xs)
        .padding(.bottom, DSSpacing.l)
    }
}
