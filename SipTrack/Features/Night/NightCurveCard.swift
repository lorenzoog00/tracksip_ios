import SwiftUI

/// A night's alcohol curve, with a mark for each drink: the same curve on the night in
/// progress and on its Summary.
struct NightCurve {
    let values: [(date: Date, value: Double)]
    let drinks: [Date]
    let start: Date
    let end: Date

    /// A night's curve; nil with no drinks. A peak after the night was closed, or still
    /// ahead tonight, is still on it.
    static func of(_ review: NightReview) -> NightCurve? {
        guard review.drinkCount > 0, !review.timeline.isEmpty else { return nil }
        return NightCurve(
            values: review.timeline.map { (date: $0.date, value: $0.bac) },
            drinks: review.entries.map(\.timestamp),
            start: review.event.startTime, end: NightStats.curveEnd(review.timeline, closed: review.end)
        )
    }
}

/// The headline number over the night's curve, in one card, on the night in progress and on
/// its Summary. With a curve, the whole card opens the full chart.
struct NightCurveCard: View {
    /// The number over the curve and what it says aloud.
    struct Headline {
        let label: String
        let value: String
        let detail: Text
        /// "Peak 0.094%, Drunk · at 12:40 AM".
        let spoken: String
    }

    let headline: Headline?
    let curve: NightCurve?
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if let curve {
            Button(action: open) {
                card(curve)
                    .contentShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
            }
            .buttonStyle(DSPlainButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(curve))
            .accessibilityHint("Opens the full chart")
            .accessibilityAddTraits(.isButton)
        } else {
            card(nil)
        }
    }

    private func spoken(_ curve: NightCurve) -> String {
        let span = String(localized: "Alcohol curve, \(NightReview.time(curve.start)) to \(NightReview.time(curve.end))")
        return headline.map { "\($0.spoken.sentence) \(span)" } ?? span
    }

    private func card(_ curve: NightCurve?) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            if let headline {
                DSStatHero(label: headline.label, value: headline.value, detail: headline.detail)
            }
            if let curve {
                VStack(spacing: DSSpacing.xxs) {
                    DSSparkline(values: curve.values, marks: curve.drinks, from: curve.start, to: curve.end)
                    footer(curve)
                }
            }
        }
        .padding(DSSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    /// When the curve starts and ends, under it, with what touching it does.
    private func footer(_ curve: NightCurve) -> some View {
        HStack(spacing: DSSpacing.xs) {
            if !dynamicTypeSize.isAccessibilitySize {
                Text(NightReview.time(curve.start))
                    .foregroundStyle(DSColor.textTertiary)
            }
            Spacer(minLength: 0)
            Label("Full chart", systemImage: "arrow.up.left.and.arrow.down.right")
                .foregroundStyle(DSColor.textSecondary)
            Spacer(minLength: 0)
            if !dynamicTypeSize.isAccessibilitySize {
                Text(NightReview.time(curve.end))
                    .foregroundStyle(DSColor.textTertiary)
            }
        }
        .dsText(.footnote)
        .lineLimit(1)
    }
}
