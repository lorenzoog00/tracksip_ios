import SwiftUI

/// "All drinks", the drawer over the night: the night's quick picks, a search, filters and
/// every drink. It reads the stores; `DrinkPickerContent` draws them.
struct DrinkPickerScreen: View {
    let eventId: String
    let onPick: (DrinkType, ServingSizeOption?) -> Void
    let onManage: () -> Void

    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(ProfileStore.self) private var profile
    @Environment(NightStore.self) private var nights
    @Environment(LiveNightController.self) private var liveNight
    @Environment(NightActions.self) private var actions
    @Environment(\.hapticEngine) private var hapticEngine
    @Environment(\.dismiss) private var dismiss
    @State private var query = DrinkPickerQuery()
    @State private var showsNewDrink = false
    @State private var createsSearchedDrink = false
    /// What it showed when a drink was picked. The drink is logged as the drawer falls: its tiles
    /// stay put, and what the drink warns of shows on the screen under it.
    @State private var closing: DrinkPickerContent.Model?

    private var model: DrinkPickerContent.Model {
        let drinks = catalog.allDrinkTypes
        let lastLogged = nights.drinks(on: eventId).reduce(into: [String: Date]()) { latest, entry in
            latest[entry.drinkTypeId] = max(latest[entry.drinkTypeId] ?? entry.timestamp, entry.timestamp)
        }
        return DrinkPickerContent.Model(
            drinks: drinks,
            quickPicks: liveNight.quickPicks(for: eventId, among: drinks),
            favorites: Set(profile.userProfile.favoriteDrinkIds),
            lastLogged: lastLogged
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                DrinkPickerContent(model: closing ?? model, query: $query, actions: DrinkPickerContent.Actions(
                    pick: pick,
                    pickOther: { drink in actions.askCustomVolume(for: drink) { pick(drink, $0) } },
                    createDrink: { createsSearchedDrink = true },
                    manage: onManage
                ))
            }
            .background(DSColor.background)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("All drinks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New drink") { showsNewDrink = true }
                }
            }
            .sheet(isPresented: $showsNewDrink) {
                DrinkFormScreen(existing: nil)
            }
            .sheet(isPresented: $createsSearchedDrink) {
                DrinkFormScreen(existing: nil, suggestedName: query.search) { drink in
                    query = DrinkPickerQuery(filter: .all, text: drink.name)
                }
            }
        }
        // Once for the whole grid: every tile buzzes through the one engine.
        .onAppear { hapticEngine.prepare() }
        // "How many milliliters?" is a notice: it has to show over this sheet.
        .noticeHost(isActive: closing == nil)
    }

    private func pick(_ drink: DrinkType, _ size: ServingSizeOption?) {
        guard closing == nil else { return }
        closing = model
        onPick(drink, size)
    }
}

/// What the drink picker shows: one filter and what is typed in its search.
struct DrinkPickerQuery: Equatable {
    enum Filter: CaseIterable {
        case favorites, all, beer, wine, spirits, cocktail

        var label: String {
            switch self {
            case .favorites: String(localized: "♥ Favorites")
            case .all: String(localized: "All")
            case .beer: String(localized: "Beer")
            case .wine: String(localized: "Wine")
            case .spirits: String(localized: "Spirits")
            case .cocktail: String(localized: "Cocktail")
            }
        }

        func matches(_ drink: DrinkType, isFavorite: Bool) -> Bool {
            switch self {
            case .favorites: isFavorite
            case .all: true
            case .beer: drink.drinkCategory == "beer"
            case .wine: drink.drinkCategory == "wine"
            case .spirits: drink.drinkCategory == "spirits" || drink.drinkCategory == "agave"
            case .cocktail: drink.drinkCategory == "cocktails"
            }
        }
    }

    var filter = Filter.all
    var text = ""

    /// What is typed, without the spaces around it.
    var search: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The quick picks show over the catalogue only on All, with nothing typed.
    var showsQuickPicks: Bool { filter == .all && search.isEmpty }

    /// The drinks the filter lets through that hold every word typed, in any order, ignoring
    /// case and accents: "gin tonic" finds "Gin & Tonic" and "jager" finds "Jägermeister".
    func drinks(_ drinks: [DrinkType], favorites: Set<String>) -> [DrinkType] {
        let words = search.split(whereSeparator: \.isWhitespace)
        return drinks.filter { drink in
            filter.matches(drink, isFavorite: favorites.contains(drink.id))
                && words.allSatisfy { drink.name.localizedStandardContains($0) }
        }
    }
}

/// The drink picker from values: what to add, the night's quick picks, the search and its
/// filters, then the drinks they let through.
struct DrinkPickerContent: View {
    struct Model {
        let drinks: [DrinkType]
        /// The lock screen's drinks, in its order (`LiveNightController.quickPicks`).
        let quickPicks: [DrinkType]
        let favorites: Set<String>
        /// When each drink was last logged tonight, by its id.
        let lastLogged: [String: Date]
    }

    struct Actions {
        /// A drink, at one of its sizes or its usual one (nil).
        var pick: (DrinkType, ServingSizeOption?) -> Void
        /// A drink at a size of the person's own.
        var pickOther: (DrinkType) -> Void
        /// A new drink, named as searched.
        var createDrink: () -> Void
        var manage: () -> Void
    }

    let model: Model
    @Binding var query: DrinkPickerQuery
    let actions: Actions

    private let columns = Array(repeating: GridItem(.flexible(), spacing: DSSpacing.s), count: 3)

    var body: some View {
        let shown = query.drinks(model.drinks, favorites: model.favorites)
        let showsQuickPicks = query.showsQuickPicks && !model.drinks.isEmpty
        let quickIds = Set(model.quickPicks.map(\.id))
        let catalogue = showsQuickPicks ? shown.filter { !quickIds.contains($0.id) } : shown
        VStack(alignment: .leading, spacing: 0) {
            DSSectionLabel(String(localized: "Add a drink"))
            Text("Tap to log a serving. Touch and hold for other sizes.")
                .dsText(.footnote, color: DSColor.textSecondary)
            if showsQuickPicks {
                DSSectionLabel(String(localized: "Quick picks"))
                grid(model.quickPicks, showsTime: true)
            }
            DSSearchField(text: $query.text, prompt: String(localized: "Search drinks…"))
                .padding(.top, DSSpacing.m)
            filters
                .padding(.vertical, DSSpacing.s)
            if shown.isEmpty {
                emptyState
            } else if !catalogue.isEmpty {
                if query.filter == .favorites {
                    DSSectionLabel(String(localized: "Your favorites"))
                } else if showsQuickPicks {
                    DSSectionLabel(String(localized: "All drinks"))
                }
                grid(catalogue, showsTime: false)
            }
            Button(action: actions.manage) {
                Label("Manage my drinks", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.dsSecondary)
            .padding(.top, DSSpacing.l)
        }
        // The filter and the quick picks, not each letter typed: results keep up with typing.
        .animation(DSMotion.travel, value: query.filter)
        .animation(DSMotion.travel, value: showsQuickPicks)
        .dsScreenColumn()
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DSSpacing.xs) {
                ForEach(DrinkPickerQuery.Filter.allCases, id: \.self) { filter in
                    Button(filter.label) { query = DrinkPickerQuery(filter: filter) }
                        .buttonStyle(.dsPill(query.filter == filter ? .primary : .neutral))
                }
            }
        }
        .scrollClipDisabled()
    }

    @ViewBuilder
    private var emptyState: some View {
        if query.filter == .favorites && query.search.isEmpty {
            DSEmptyState(title: String(localized: "No favorites yet"), message: String(localized: "Add them in the Drinks tab."))
        } else {
            DSEmptyState(title: String(localized: "No drinks match your search")) {
                if query.filter == .all && !query.search.isEmpty {
                    Button(action: actions.createDrink) {
                        Label("Create a drink", systemImage: "plus")
                    }
                    .buttonStyle(.dsPill)
                }
            }
        }
    }

    private func grid(_ drinks: [DrinkType], showsTime: Bool) -> some View {
        LazyVGrid(columns: columns, spacing: DSSpacing.s) {
            ForEach(drinks) { drink in
                DrinkTile(drink: drink, lastLogged: showsTime ? model.lastLogged[drink.id] : nil, actions: actions)
            }
        }
    }
}

/// One drink of the grid: a tap logs its usual serving, a touch and hold has its sizes.
private struct DrinkTile: View {
    let drink: DrinkType
    let lastLogged: Date?
    let actions: DrinkPickerContent.Actions

    var body: some View {
        // No haptic here: the log itself plays the confirmation tap, so it follows a drink
        // that was logged, not a press cancelled by a scroll or held back by the warning.
        Button { actions.pick(drink, nil) } label: {
            VStack(spacing: DSSpacing.xs) {
                Image(systemName: drink.sfSymbol)
                    .dsText(.title, weight: .medium, color: drink.color)
                    // Drawn in its circle, which does not grow with the text.
                    .dynamicTypeSize(.large)
                    .frame(width: DSSize.drinkTileIcon, height: DSSize.drinkTileIcon)
                    .background(drink.color.opacity(lastLogged == nil ? 0.14 : 0.22), in: Circle())
                Text(drink.name)
                    .dsText(.body, weight: .semibold, color: DSColor.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
                Text(lastLogged.map { NightReview.time($0) } ?? String(format: "%.1f%%", drink.defaultAbv))
                    .dsText(.footnote, color: lastLogged == nil ? DSColor.textTertiary : DSColor.textSecondary)
            }
            .padding(DSSpacing.xs)
            .frame(maxWidth: .infinity, minHeight: DSSize.drinkTile, maxHeight: .infinity)
            .background(lastLogged == nil ? DSColor.surface : DSColor.surfaceRaised,
                        in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            // Three to a row: past this a name no longer fits, and breaks inside its words.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .buttonStyle(PressableTile())
        .contextMenu {
            DrinkSizeOptions(drink: drink, pick: actions.pick, pickOther: actions.pickOther)
        }
    }
}

/// A drink's sizes and "Other…", for the menu a touch and hold opens.
struct DrinkSizeOptions: View {
    let drink: DrinkType
    let pick: (DrinkType, ServingSizeOption?) -> Void
    let pickOther: (DrinkType) -> Void

    var body: some View {
        ForEach(drink.servingSizeOptions) { size in
            Button { pick(drink, size) } label: {
                Label("\(size.label) · \(size.volumeMl.formatted(.number.precision(.fractionLength(0...2)))) mL",
                      systemImage: "drop.fill")
            }
        }
        Button { pickOther(drink) } label: {
            Label("Other…", systemImage: "ellipsis")
        }
    }
}
