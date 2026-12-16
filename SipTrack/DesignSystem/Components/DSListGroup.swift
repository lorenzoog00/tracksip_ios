import SwiftUI

/// A rounded group of rows, with a separator between each two. Every list in the app is
/// made of these: put `DSListRow`s in it, or a `ForEach` of them.
struct DSListGroup<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id {
                        DSSeparator()
                    }
                    row
                }
            }
        }
        .background(DSColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }
}

/// The line between two rows of a group.
struct DSSeparator: View {
    init() {}

    var body: some View {
        DSColor.separator
            .frame(height: DSSize.hairline)
            .accessibilityHidden(true)
    }
}
