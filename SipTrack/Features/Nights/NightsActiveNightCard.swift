import SwiftUI

/// The night running now, as the Nights screen shows it.
nonisolated struct NightsActiveNight {
    var name: String
    var bac: Double
    /// The alcohol stage at that level and its colour, which is information.
    var stageName: String
    var stageColor: Color
    var drinks: Int
    /// How long the night has run: "1h 20m".
    var elapsed: String

    var bacText: String { String(format: "%.3f", bac) }
    var drinksText: String { drinks == 1 ? "1 drink" : "\(drinks) drinks" }

    /// "45m" under an hour, "1h 20m" from there.
    static func elapsedText(minutes: Int) -> String {
        let minutes = max(0, minutes)
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

/// The running night at the top of Nights: live in green, the alcohol level in its stage's
/// colour, and the way into the night. It is a label; the screen wraps it in the link.
struct NightsActiveNightCard: View {
    private let night: NightsActiveNight
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(night: NightsActiveNight) {
        self.night = night
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: DSSpacing.xs) {
                Text("● Live")
                    .dsText(.footnote, weight: .semibold)
                    .foregroundStyle(DSColor.success)
                Spacer(minLength: 0)
                Text(night.elapsed)
                    .dsText(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(DSColor.textSecondary)
            }
            level
            footer
        }
        .padding(DSSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.surface, in: shape)
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live night, \(night.name). \(night.stageName), \(night.bacText) percent. \(night.drinksText), \(night.elapsed).")
        .accessibilityHint("Opens the night")
    }

    /// The level and its stage side by side, or one over the other when they don't fit.
    private var level: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: DSSpacing.s) {
                levelText
                stageText
            }
            VStack(alignment: .leading, spacing: 0) {
                levelText
                stageText
            }
        }
    }

    private var levelText: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(night.bacText)
                .dsText(.display)
                .monospacedDigit()
            Text("%")
                .dsText(.title)
        }
        .foregroundStyle(night.stageColor)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }

    private var stageText: some View {
        Text(night.stageName)
            .dsText(.headline)
            .foregroundStyle(night.stageColor)
            .lineLimit(1)
    }

    @ViewBuilder
    private var footer: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                nameText
                    .lineLimit(2)
                HStack(spacing: DSSpacing.xs) {
                    drinksLine
                    Spacer(minLength: 0)
                    chevron
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: DSSpacing.xs) {
                nameText
                    .lineLimit(1)
                Spacer(minLength: 0)
                drinksLine
                chevron
            }
        }
    }

    private var nameText: some View {
        Text(night.name)
            .dsText(.body, weight: .medium)
            .foregroundStyle(DSColor.textSecondary)
    }

    private var drinksLine: some View {
        Text(night.drinksText)
            .dsText(.body, weight: .semibold)
            .monospacedDigit()
            .foregroundStyle(DSColor.textPrimary)
            .lineLimit(1)
            .layoutPriority(1)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .dsText(.footnote, weight: .semibold)
            .foregroundStyle(DSColor.textTertiary)
    }
}
