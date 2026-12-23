import SwiftUI

/// "Heads up": a drink that would take the night past its driving limit or its ceiling,
/// held back with what it would do and what to do instead.
struct OverLimitWarningSheet: View {
    let warning: PendingDrinkWarning
    let onDrinkAnyway: () -> Void
    let onAddWater: () -> Void
    let onAddSnack: () -> Void
    let onWait: () -> Void
    let onCancel: () -> Void

    private var isDriving: Bool { warning.thresholdLabel == "driving limit" }

    var body: some View {
        let stage = IntoxicationStage.stage(for: warning.projectedBAC)
        let over = max(0, warning.projectedBAC - warning.threshold)

        // Scrolls only when it has to, at the larger text sizes.
        ViewThatFits(in: .vertical) {
            sheet(stage: stage, over: over)
            ScrollView { sheet(stage: stage, over: over) }
        }
        .frame(maxWidth: .infinity)
        .background(DSColor.background.ignoresSafeArea())
    }

    private func sheet(stage: IntoxicationStage, over: Double) -> some View {
        VStack(spacing: DSSpacing.l) {
            VStack(spacing: DSSpacing.xs) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .dsText(.largeTitle, weight: .semibold, color: stage.color)
                Text("Heads up")
                    .dsText(.largeTitle, weight: .bold, color: DSColor.textPrimary)
                Text(isDriving
                     ? "With this \(warning.drinkType.name) your BAC is estimated to reach the edge of your driving limit."
                     : "This \(warning.drinkType.name) would push you past your ceiling.")
                    .dsText(.body, color: DSColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, DSSpacing.l)

            VStack(spacing: DSSpacing.s) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DSSpacing.m) { levels(stage) }
                    VStack(spacing: DSSpacing.xs) { levels(stage) }
                }
                Text("That's \(BACFormat.percent(over)) over.")
                    .dsText(.body, weight: .medium, color: stage.color)
            }

            VStack(spacing: DSSpacing.xs) {
                option(String(localized: "Wait ~\(warning.waitMinutes) min"),
                       detail: String(localized: "Your body burns it off — then this drink is in range"),
                       icon: "hourglass", tint: DSColor.textPrimary, action: onWait)
                option(String(localized: "Add a glass of water"), detail: String(localized: "Doesn't lower BAC, but paces the night"),
                       icon: "drop.fill", tint: DSColor.water, action: onAddWater)
                option(String(localized: "Grab a snack"), detail: String(localized: "Slows absorption of any drink you have next"),
                       icon: "fork.knife", tint: DSColor.food, action: onAddSnack)
                Button("Drink anyway", action: onDrinkAnyway)
                    .buttonStyle(.dsDestructive)
                    .padding(.top, DSSpacing.xs)
                Button("Cancel", action: onCancel)
                    .buttonStyle(.dsSecondary)
            }
        }
        .padding(.horizontal, DSSpacing.l)
        .padding(.bottom, DSSpacing.l)
    }

    /// Now, the peak ahead, and the line it crosses.
    @ViewBuilder
    private func levels(_ stage: IntoxicationStage) -> some View {
        level(String(localized: "Now"), warning.currentBAC, color: DSColor.textSecondary)
        Image(systemName: "arrow.right")
            .dsText(.body, weight: .bold, color: DSColor.textTertiary)
            .accessibilityHidden(true)
        level(String(localized: "Peak ahead"), warning.projectedBAC, color: stage.color)
        Image(systemName: "minus")
            .dsText(.body, weight: .bold, color: DSColor.textTertiary)
            .accessibilityHidden(true)
        level(isDriving ? String(localized: "Warn at") : String(localized: "Ceiling"), warning.threshold, color: DSColor.textSecondary)
    }

    private func level(_ label: String, _ value: Double, color: Color) -> some View {
        VStack(spacing: DSSpacing.xxs / 2) {
            Text(BACFormat.text(value))
                .dsNumber(.title, weight: .bold, color: color)
            Text(label)
                .dsText(.footnote, weight: .medium, color: DSColor.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }

    private func option(_ title: String, detail: String, icon: String, tint: Color,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            DSListRow(title, subtitle: Text(detail), titleWeight: .semibold, subtitleLineLimit: 2,
                      accessory: .chevron, leading: { DSIconTile(systemName: icon, tint: tint) })
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        }
        .buttonStyle(.dsListRow)
    }
}
