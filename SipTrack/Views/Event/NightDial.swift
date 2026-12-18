import SwiftUI

/// The lock screen's three drinks under the thumb (`QuickPicks`): a tap logs one, a hold
/// has the other sizes.
struct NightDial: View {
    let drinks: [DrinkType]
    /// How many of each have been logged tonight, by drink type id.
    let counts: [String: Int]
    let onPick: (DrinkType, ServingSizeOption?) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            ForEach(drinks) { drink in
                button(drink)
            }
        }
        .frame(maxWidth: .infinity)
        // A drink new to the row fades in where the one that left was.
        .animation(.easeInOut(duration: 0.3), value: drinks.map(\.id))
    }

    private func button(_ drink: DrinkType) -> some View {
        let count = counts[drink.id] ?? 0
        return Menu {
            ForEach(drink.servingSizeOptions) { size in
                Button {
                    onPick(drink, size)
                } label: {
                    Label("\(size.label) · \(size.volumeMl.formatted(.number.precision(.fractionLength(0...2)))) mL",
                          systemImage: "drop.fill")
                }
            }
            Button {
                DrinkPickerList.askCustomVolume(for: drink) { onPick(drink, $0) }
            } label: {
                Label("Other…", systemImage: "ellipsis")
            }
        } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    Circle()
                        .fill(drink.color.opacity(0.18))
                        .overlay(Circle().strokeBorder(drink.color.opacity(0.7), lineWidth: 1.5))
                        .overlay {
                            Image(systemName: drink.sfSymbol)
                                .font(.system(size: 32, weight: .medium))
                                .foregroundStyle(drink.color)
                        }
                        .frame(width: 84, height: 84)
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.black)
                            .contentTransition(.numericText(value: Double(count)))
                            .frame(minWidth: 24, minHeight: 24)
                            .background(drink.color, in: Circle())
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                Text(drink.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
                    .frame(width: 96)
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: count)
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
