import SwiftUI

/// How many drinks the Lock Screen takes from this page.
enum LockScreenDrinks {
    static let limit = 3

    /// The ids after a tap on a drink: a chosen one leaves, another joins at the end while
    /// there is room. The order is the order of the Lock Screen's buttons.
    static func toggled(_ id: String, in chosen: [String]) -> [String] {
        if chosen.contains(id) { return chosen.filter { $0 != id } }
        guard chosen.count < limit else { return chosen }
        return chosen + [id]
    }
}

// MARK: - Lock Screen drinks

/// The drinks the Lock Screen and the Dynamic Island offer after the night's own: the ones
/// chosen, numbered in their order, then the rest with a "+".
struct LockScreenDrinksScreen: View {
    @Environment(ProfileStore.self) private var profileStore
    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(\.playHaptic) private var playHaptic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var chosenIds: [String] {
        Array(profileStore.userProfile.liveActivityDrinkIds.prefix(LockScreenDrinks.limit))
    }

    var body: some View {
        let chosen = chosenIds.compactMap { id in catalog.allDrinkTypes.first { $0.id == id } }
        let more = catalog.allDrinkTypes.filter { !chosenIds.contains($0.id) }
        SettingsScrollPage(String(localized: "Lock Screen drinks")) {
            SettingsSection(String(localized: "On your Lock Screen")) {
                if chosen.isEmpty {
                    DSListRow(String(localized: "None yet"), subtitle: Text("Add up to \(LockScreenDrinks.limit) from the list below."),
                              size: .regular, subtitleLineLimit: nil)
                } else {
                    ForEach(Array(chosen.enumerated()), id: \.element.id) { index, drink in
                        drinkRow(drink, position: index + 1)
                    }
                }
            } footer: {
                Text("Your Lock Screen and Dynamic Island show the same Quick Picks as the drink list: the night's latest drinks first, then your favorites, then the drinks you choose here.")
            }
            SettingsSection(String(localized: "More drinks")) {
                ForEach(more, id: \.id) { drink in
                    drinkRow(drink, position: nil)
                }
            }
        }
    }

    private func drinkRow(_ drink: DrinkType, position: Int?) -> some View {
        let isFull = chosenIds.count >= LockScreenDrinks.limit
        return Button {
            playHaptic(.light)
            withAnimation(reduceMotion ? DSMotion.fade : DSMotion.travel) {
                save(LockScreenDrinks.toggled(drink.id, in: chosenIds))
            }
        } label: {
            DSListRow(drink.name, size: .compact, leading: {
                DSIconTile(systemName: drink.sfSymbol)
            }, trailing: {
                if let position {
                    HStack(spacing: DSSpacing.xs) {
                        Text("\(position)")
                            .dsText(.footnote, weight: .bold)
                            .monospacedDigit()
                            .foregroundStyle(DSColor.textSecondary)
                        Image(systemName: "minus.circle.fill")
                            .dsText(.title)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                } else {
                    Image(systemName: "plus.circle.fill")
                        .dsText(.title)
                        .foregroundStyle(isFull ? DSColor.textTertiary : DSColor.textPrimary)
                }
            })
        }
        .buttonStyle(.dsListRow)
        .disabled(position == nil && isFull)
        .accessibilityLabel(position.map { String(localized: "\(drink.name), number \($0)") } ?? drink.name)
        .accessibilityHint(position == nil ? String(localized: "Adds it to the Lock Screen") : String(localized: "Removes it from the Lock Screen"))
    }

    /// As the old picker did: the whole profile, not `updateSetting`.
    private func save(_ ids: [String]) {
        profileStore.edit { $0.liveActivityDrinkIds = ids }
    }
}
