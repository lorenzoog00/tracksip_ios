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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
            ZStack {
                if rows.isEmpty {
                    DSEmptyState(systemImage: filter == .favorites ? "heart" : "wineglass",
                                 title: filter == .favorites ? String(localized: "No favorites yet") : String(localized: "No drinks here"),
                                 message: filter == .favorites ? String(localized: "Tap the heart on a drink to keep it here.") : nil)
                        .transition(.opacity)
                }
            }
            .animation(DSMotion.fade, value: rows.isEmpty)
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
                Button("New drink", systemImage: "plus", action: actions.create)
            }
        }
    }

    private var pills: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DSSpacing.xs) {
                    ForEach(DrinkFilter.allCases, id: \.self) { option in
                        Button(option.title) {
                            filter = option
                            withAnimation(reduceMotion ? nil : DSMotion.scroll) { scroll.scrollTo(option, anchor: .center) }
                        }
                        .buttonStyle(.dsPill(option == filter ? .primary : .neutral))
                        .accessibilityAddTraits(option == filter ? .isSelected : [])
                    }
                }
                // The pills alone: the list under them changes at once.
                .animation(DSMotion.fade, value: filter)
                .padding(.horizontal, DSSpacing.m)
            }
        }
    }

    private func rowView(_ row: DrinkRowItem) -> some View {
        let favoriteLabel = row.isFavorite ? String(localized: "Remove \(row.name) from Favorites")
                                           : String(localized: "Add \(row.name) to Favorites")
        return Button { actions.edit(row.id) } label: {
            DSListRow(row.name, subtitle: Text(row.detail)) {
                DSIconTile(systemName: row.icon)
            } trailing: {
                HStack(spacing: DSSpacing.xs) {
                    Button { actions.favorite(row.id) } label: {
                        glyph(row.isFavorite ? "heart.fill" : "heart", style: .body, weight: .medium,
                              color: row.isFavorite ? DSColor.textPrimary : DSColor.textTertiary)
                    }
                    .buttonStyle(DSPlainButtonStyle())
                    glyph("chevron.right", style: .footnote, weight: .semibold, color: DSColor.textTertiary)
                        .guideHighlight(highlightsCalories, radius: DSRadius.inner)
                }
                .accessibilityHidden(true)
            }
        }
        .buttonStyle(.dsListRow)
        .accessibilityValue(row.isFavorite ? DrinkFilter.favorites.title : "")
        // The heart, for VoiceOver: a button's label reads as one element.
        .accessibilityActions { Button(favoriteLabel) { actions.favorite(row.id) } }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { actions.edit(row.id) }
            Button(row.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                   systemImage: row.isFavorite ? "heart.slash" : "heart") { actions.favorite(row.id) }
            Button(row.isPreset ? "Reset to Default" : "Delete", systemImage: "trash", role: .destructive) {
                actions.delete(row.id)
            }
        }
    }

    /// A glyph at the end of a row; it keeps its size at every text size.
    private func glyph(_ systemName: String, style: DSTextStyle, weight: Font.Weight, color: Color) -> some View {
        Image(systemName: systemName)
            .dsText(style, weight: weight)
            .dynamicTypeSize(.large)
            .contentTransition(.symbolEffect(.replace))
            .foregroundStyle(color)
            .animation(DSMotion.fade, value: systemName)
            .frame(width: DSSize.iconTile, height: DSSize.iconTile)
            .dsTouchTarget(width: DSSize.iconTile, height: DSSize.iconTile)
    }
}
