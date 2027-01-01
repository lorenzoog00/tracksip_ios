import SwiftUI

/// A rounded group of rows, with a separator between each two. Every list in the app is
/// made of these: put `DSListRow`s in it, or a `ForEach` of them.
struct DSListGroup<Content: View>: View {
    @ViewBuilder let content: Content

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
    var body: some View {
        DSColor.separator
            .frame(height: DSSize.hairline)
            .accessibilityHidden(true)
    }
}

extension View {
    /// The small print right under a group: what its numbers mean, or what a row does.
    func dsGroupNote() -> some View {
        dsText(.footnote, color: DSColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DSSpacing.xxs)
            .padding(.top, DSSpacing.xs)
    }
}
