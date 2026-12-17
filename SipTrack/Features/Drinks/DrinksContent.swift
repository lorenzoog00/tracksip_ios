import SwiftUI

/// What the Drinks list asks for when it is touched.
struct DrinksActions {
    var edit: (String) -> Void
    var favorite: (String) -> Void
    var delete: (String) -> Void
    var create: () -> Void

    static let inert = DrinksActions(edit: { _ in }, favorite: { _ in }, delete: { _ in }, create: {})
}

/// The Drinks screen: filter pills, every drink as a row (its icon, name, pour, a heart for
/// Favorites, and the way into its form), and New drink at the bottom.
struct DrinksContent: View {
    let rows: [DrinkRowItem]
    @Binding var filter: DrinkFilter
    /// Arrived from Getting Started to set calories: the way into each form is outlined.
    let highlightsCalories: Bool
    let actions: DrinksActions

    var body: some View {
        List {
            Section {
                ForEach(rows) { row in
                    rowView(row)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(DSColor.surface)
                        .listRowSeparatorTint(DSColor.separator)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, DSSpacing.xs, for: .scrollContent)
        .environment(\.defaultMinListRowHeight, DSSize.row)
        .overlay {
            if rows.isEmpty {
                DSEmptyState(systemImage: filter == .favorites ? "heart" : "wineglass",
                             title: filter == .favorites ? "No favorites yet" : "No drinks here",
                             message: filter == .favorites ? "Tap the heart on a drink to keep it here." : nil)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                if highlightsCalories {
                    Label("Tap a drink to edit its calories per serving.", systemImage: "arrow.down")
                        .dsText(.footnote, weight: .semibold)
                        .foregroundStyle(DSColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, DSSpacing.m)
                }
                pills
            }
            .padding(.vertical, DSSpacing.xs)
            .background(DSColor.background)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("New drink", action: actions.create)
                .buttonStyle(.dsPrimary)
                .padding(.horizontal, DSSpacing.m)
                .padding(.vertical, DSSpacing.s)
                .background(DSColor.background)
        }
        .background(DSColor.background)
        .navigationTitle("Drinks")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: actions.create) {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New drink")
            }
        }
    }

    private var pills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DSSpacing.xs) {
                ForEach(DrinkFilter.allCases, id: \.self) { option in
                    Button(option.title) {
                        filter = option
                    }
                    .buttonStyle(.dsPill(option == filter ? .primary : .neutral))
                    .accessibilityAddTraits(option == filter ? .isSelected : [])
                }
            }
            .padding(.horizontal, DSSpacing.m)
        }
    }

    private func rowView(_ row: DrinkRowItem) -> some View {
        DSListRow(row.name, subtitle: Text(row.detail),
                  leading: { DSIconTile(systemName: row.icon) },
                  trailing: {
                      HStack(spacing: DSSpacing.xs) {
                          Button {
                              actions.favorite(row.id)
                          } label: {
                              Image(systemName: row.isFavorite ? "heart.fill" : "heart")
                                  .dsText(.body, weight: .medium)
                                  .dynamicTypeSize(.large)
                                  .foregroundStyle(row.isFavorite ? DSColor.textPrimary : DSColor.textTertiary)
                                  .frame(width: DSSize.iconTile, height: DSSize.iconTile)
                                  .dsTouchTarget(width: DSSize.iconTile, height: DSSize.iconTile)
                          }
                          .buttonStyle(DSPlainButtonStyle())
                          .accessibilityLabel(row.isFavorite ? "Remove \(row.name) from Favorites"
                                                             : "Add \(row.name) to Favorites")
                          Button {
                              actions.edit(row.id)
                          } label: {
                              Image(systemName: "chevron.right")
                                  .dsText(.footnote, weight: .semibold)
                                  .dynamicTypeSize(.large)
                                  .foregroundStyle(DSColor.textTertiary)
                                  .frame(width: DSSize.iconTile, height: DSSize.iconTile)
                                  .dsTouchTarget(width: DSSize.iconTile, height: DSSize.iconTile)
                          }
                          .buttonStyle(DSPlainButtonStyle())
                          .guideHighlight(highlightsCalories, radius: DSRadius.inner)
                          .accessibilityLabel("Edit \(row.name)")
                      }
                  })
            .contentShape(Rectangle())
            .onTapGesture { actions.edit(row.id) }
            .contextMenu {
                Button {
                    actions.edit(row.id)
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                Button {
                    actions.favorite(row.id)
                } label: {
                    Label(row.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                          systemImage: row.isFavorite ? "heart.slash" : "heart")
                }
                Button(role: .destructive) {
                    actions.delete(row.id)
                } label: {
                    Label(row.isPreset ? "Reset to Default" : "Delete", systemImage: "trash")
                }
            }
    }
}
