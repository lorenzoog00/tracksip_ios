import SwiftUI

/// The lock screen's three drinks under the thumb (`QuickPicks`): a tap logs one, a hold
/// has the other sizes.
struct NightDial: View {
    let drinks: [DrinkType]
    /// How many of each have been logged tonight, by drink type id.
    let counts: [String: Int]
    let onPick: (DrinkType, ServingSizeOption?) -> Void
    @Environment(NightActions.self) private var actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: DSSpacing.m) {
            ForEach(drinks) { drink in
                button(drink)
            }
        }
        .frame(maxWidth: .infinity)
        // A drink new to the row fades in where the one that left was.
        .animation(DSMotion.fade, value: drinks.map(\.id))
        // Three to a row: past this a name no longer fits under its circle.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func button(_ drink: DrinkType) -> some View {
        let count = counts[drink.id] ?? 0
        return Menu {
            DrinkSizeOptions(drink: drink, pick: onPick, pickOther: { drink in
                actions.askCustomVolume(for: drink) { onPick(drink, $0) }
            })
        } label: {
            VStack(spacing: DSSpacing.xs) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: drink.sfSymbol)
                        .dsText(.largeTitle, weight: .medium, color: drink.color)
                        .dynamicTypeSize(.large)
                        .frame(width: DSSize.dialButton, height: DSSize.dialButton)
                        .background(drink.color.opacity(0.18), in: Circle())
                        .overlay(Circle().strokeBorder(drink.color.opacity(0.7), lineWidth: 1.5))
                    if count > 0 {
                        Text("\(count)")
                            .dsText(.footnote, weight: .bold, color: DSColor.onPrimary)
                            .contentTransition(.numericText(value: Double(count)))
                            .frame(minWidth: DSSize.dialBadge, minHeight: DSSize.dialBadge)
                            .background(drink.color, in: Circle())
                            .transition(reduceMotion ? .opacity : AnyTransition.scale.combined(with: .opacity))
                    }
                }
                Text(drink.name)
                    .dsText(.body, weight: .semibold, color: DSColor.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
                    .frame(width: DSSize.dialLabel)
            }
            .animation(DSMotion.snap, value: count)
            .contentShape(Rectangle())
        } primaryAction: {
            onPick(drink, nil)
        }
        .menuStyle(.button)
        .buttonStyle(PressableTile())
        .menuOrder(.fixed)
        .accessibilityLabel("Log \(drink.name)")
        .accessibilityValue(count == 1 ? "1 tonight" : "\(count) tonight")
    }
}

/// All drinks, Water, Food and End, under the dial.
struct NightActionRow: View {
    let onAllDrinks: () -> Void
    let onWater: () -> Void
    let onFood: () -> Void
    let onEnd: () -> Void
    let guideTarget: EventGuideTarget?

    var body: some View {
        HStack(spacing: DSSpacing.xs) {
            tile(String(localized: "All drinks"), icon: "square.grid.2x2.fill", tint: DSColor.textPrimary, action: onAllDrinks)
            tile(String(localized: "Water"), icon: "drop.fill", tint: DSColor.water, action: onWater)
                .guideHighlight(guideTarget == .water, radius: DSRadius.control)
            tile(String(localized: "Food"), icon: "fork.knife", tint: DSColor.food, action: onFood)
            tile(String(localized: "End"), icon: "moon.stars.fill", tint: DSColor.danger, action: onEnd)
                .accessibilityLabel("End night")
        }
        .padding(.horizontal, DSSpacing.m)
    }

    private func tile(_ label: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
        return Button(action: action) {
            VStack(spacing: DSSpacing.xxs) {
                Image(systemName: icon)
                    .dsText(.title, weight: .semibold)
                Text(label)
                    .dsText(.footnote, weight: .semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: DSSize.nightAction)
            .background(tint.opacity(0.10), in: shape)
            .overlay(shape.stroke(tint.opacity(0.25), lineWidth: DSSize.hairline))
            .contentShape(shape)
        }
        .buttonStyle(DSPlainButtonStyle())
        // Four to a row.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}
