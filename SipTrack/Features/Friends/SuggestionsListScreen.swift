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
    let snapshot: FriendsSnapshot
    let find: FindFriendsStore
    let handlers: FriendsRowHandlers

    var body: some View {
        let matches = find.contactResult.map { FriendsLayout.contactMatches($0, snapshot: snapshot) } ?? []
        let suggested = FriendsLayout.suggestions(find.suggestions, snapshot: snapshot, contactMatches: matches)
        VStack(alignment: .leading, spacing: 0) {
            if suggested.isEmpty {
                DSEmptyState(title: String(localized: "No one to suggest yet"),
                             message: String(localized: "When your friends add friends, people you might know show up here."))
            } else {
                DSListGroup {
                    ForEach(suggested) { suggestion in
                        PersonRow(profile: suggestion.profile, detail: suggestion.subtitle, reason: suggestion.reason,
                                  handlers: handlers)
                    }
                }
            }
        }
        .dsScreenColumn()
    }
}
