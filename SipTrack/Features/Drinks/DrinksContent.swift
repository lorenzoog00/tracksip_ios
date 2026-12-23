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
                             title: filter == .favorites ? String(localized: "No favorites yet") : String(localized: "No drinks here"),
                             message: filter == .favorites ? String(localized: "Tap the heart on a drink to keep it here.") : nil)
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
                          rowButton(row.isFavorite ? "heart.fill" : "heart", style: .body, weight: .medium,
                                    color: row.isFavorite ? DSColor.textPrimary : DSColor.textTertiary,
                                    label: row.isFavorite ? String(localized: "Remove \(row.name) from Favorites")
                                                          : String(localized: "Add \(row.name) to Favorites")) {
                              actions.favorite(row.id)
                          }
                          rowButton("chevron.right", style: .footnote, weight: .semibold, color: DSColor.textTertiary,
                                    label: String(localized: "Edit \(row.name)")) {
                              actions.edit(row.id)
                          }
                          .guideHighlight(highlightsCalories, radius: DSRadius.inner)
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

    /// A glyph at the end of a row that does one thing; it keeps its size at every text size.
    private func rowButton(_ systemName: String, style: DSTextStyle, weight: Font.Weight, color: Color,
                           label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .dsText(style, weight: weight)
                .dynamicTypeSize(.large)
                .foregroundStyle(color)
                .frame(width: DSSize.iconTile, height: DSSize.iconTile)
                .dsTouchTarget(width: DSSize.iconTile, height: DSSize.iconTile)
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityLabel(label)
    }
}
