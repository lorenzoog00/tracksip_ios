import SwiftUI

/// A line of tonight's log: a drink, a glass of water or food, and when.
struct NightLogRow: View {
    let item: NightLogItem
    /// The drink's type, for a drink.
    let drinkType: DrinkType?
    /// The latest drink counts up how long it has been in hand.
    let isLatestDrink: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    /// At the accessibility sizes the time goes under the name, which then has the width.
    private var isStacked: Bool { typeSize.isAccessibilitySize }

    private var arrangement: AnyLayout {
        isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xxs))
            : AnyLayout(HStackLayout(spacing: DSSpacing.xs))
    }

    var body: some View {
        HStack(spacing: DSSpacing.s) {
            Image(systemName: symbol)
                .dsText(.headline, color: tint)
                .dynamicTypeSize(.large)
                .frame(width: DSSize.nightLogIcon, height: DSSize.nightLogIcon)
                .background(tint.opacity(0.16), in: Circle())

            arrangement {
                VStack(alignment: .leading, spacing: DSSpacing.xxs / 2) {
                    Text(title)
                        .dsText(.headline, color: DSColor.textPrimary)
                        .lineLimit(isStacked ? nil : 1)
                    if let detail {
                        Text(detail)
                            .dsText(.footnote, color: DSColor.textSecondary)
                            .lineLimit(isStacked ? nil : 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: isStacked ? .leading : .trailing, spacing: DSSpacing.xxs / 2) {
                    Text(item.timestamp, style: .time)
                        .dsText(.body, weight: .medium, color: DSColor.textSecondary)
                    if isLatestDrink, Date().timeIntervalSince(item.timestamp) < 6 * 60 * 60 {
                        HStack(spacing: DSSpacing.xxs) {
                            Image(systemName: "timer")
                            Text(item.timestamp, style: .timer)
                                .monospacedDigit()
                                .multilineTextAlignment(.trailing)
                                .frame(minWidth: DSSize.nightLogTimer, alignment: .trailing)
                        }
                        .dsText(.footnote, weight: .semibold, color: tint)
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            if case .drink = item {
                Image(systemName: "chevron.right")
                    .dsText(.footnote, weight: .semibold, color: DSColor.textTertiary)
            }
        }
        .padding(DSSpacing.s)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        .contentShape(Rectangle())
    }

    private var tint: Color {
        switch item {
        case .drink: drinkType?.color ?? DSColor.accent
        case .water: DSColor.water
        case .food: DSColor.food
        }
    }

    private var symbol: String {
        switch item {
        case .drink: drinkType?.sfSymbol ?? "cup.and.saucer.fill"
        case .water: "drop.fill"
        case .food: "fork.knife"
        }
    }

    private var title: String {
        switch item {
        case .drink(let entry):
            let name = drinkType?.name ?? String(localized: "Drink")
            return entry.quantity > 1 ? "\(entry.quantity) × \(name)" : name
        case .water:
            return String(localized: "Water")
        case .food(let entry):
            return entry.type.displayName
        }
    }

    private var detail: String? {
        switch item {
        case .drink(let entry):
            var parts: [String] = []
            if let size = entry.servingSizeLabel { parts.append(String(localized: String.LocalizationValue(size))) }
            if let volume = entry.volumeOverrideMl ?? drinkType?.defaultVolumeMl { parts.append("\(Int(volume)) ml") }
            if let abv = entry.abvOverride ?? drinkType?.defaultAbv, abv > 0 {
                parts.append(String(format: "%.0f%%", abv))
            }
            if let comment = entry.comment, !comment.isEmpty { parts.append(comment) }
            return parts.joined(separator: " · ")
        case .water(let entry):
            return "\(Int(entry.volumeMl)) ml"
        case .food:
            return nil
        }
    }
}
