import SwiftUI

/// "Water": the person's usual glass, ready to add with one tap, or another amount picked
/// from the common sizes or stepped up and down.
struct WaterSheet: View {
    let onAdd: (_ volumeMl: Double) -> Void
    let onCancel: () -> Void
    @State private var amount: Double
    /// The digits rolling to another amount, on the sheet and on its button at once.
    private static let roll: Animation = .snappy

    /// - Parameter usual: The amount it opens at, the person's last glass
    ///   (`NightStore.usualWaterMl`).
    init(usual: Double, onAdd: @escaping (Double) -> Void, onCancel: @escaping () -> Void) {
        self.onAdd = onAdd
        self.onCancel = onCancel
        _amount = State(initialValue: WaterAmount.clamped(usual))
    }

    var body: some View {
        VStack(spacing: DSSpacing.l) {
            Text("Water")
                .dsText(.headline, color: DSColor.textPrimary)

            HStack(spacing: DSSpacing.l) {
                DSIconButton(systemName: "minus", label: String(localized: "Less water")) {
                    amount = WaterAmount.stepped(amount, by: -1)
                }
                .disabled(amount <= WaterAmount.range.lowerBound)
                Text(WaterAmount.text(amount))
                    .dsText(.display, color: DSColor.water)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: amount))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
                DSIconButton(systemName: "plus", label: String(localized: "More water")) {
                    amount = WaterAmount.stepped(amount, by: 1)
                }
                .disabled(amount >= WaterAmount.range.upperBound)
            }

            DSSegmentedControl(selection: $amount,
                               segments: WaterAmount.sizes.map { (value: $0, title: "\(Int($0))") })
                .accessibilityLabel("Common amounts, in milliliters")

            VStack(spacing: DSSpacing.xs) {
                Button("Add \(WaterAmount.text(amount))") { onAdd(amount) }
                    .buttonStyle(.dsPrimary)
                    .contentTransition(.numericText(value: amount))
                Button("Cancel", action: onCancel)
                    .buttonStyle(.dsPill)
            }
        }
        .animation(Self.roll, value: amount)
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.l)
        .frame(maxWidth: .infinity)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

/// The amounts of water a glass is logged at.
nonisolated enum WaterAmount {
    /// A glass, before the person has logged one.
    static let glass: Double = 250
    /// The common sizes: a small glass, a glass, a can, a bottle, a large bottle.
    static let sizes: [Double] = [150, 250, 330, 500, 750]
    static let step: Double = 50
    static let range: ClosedRange<Double> = 50...2_000

    static func clamped(_ volumeMl: Double) -> Double {
        min(max(volumeMl, range.lowerBound), range.upperBound)
    }

    /// `steps` steps up or down from the nearest step, within the range.
    static func stepped(_ volumeMl: Double, by steps: Int) -> Double {
        clamped(((volumeMl / step).rounded() + Double(steps)) * step)
    }

    /// "250 mL".
    static func text(_ volumeMl: Double) -> String {
        "\(Int(volumeMl.rounded())) mL"
    }
}
