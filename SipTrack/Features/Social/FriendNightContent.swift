import SwiftUI

/// A friend's night: who, live or when it ended, the BAC curve, its numbers and every
/// drink. Nil once the night is no longer there to see.
struct FriendNightContent: View {
    let night: FriendNightSummary?

    var body: some View {
        if let night {
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.l) {
                    header(night)
                    chart(night)
                    DSStatGrid {
                        DSStatCell(value: BACFormat.text(night.peak), label: String(localized: "Peak"), tone: .bac(night.peak))
                        DSStatCell(value: "\(night.drinkCount)", label: String(localized: "Drinks"))
                        DSStatCell(value: night.duration, label: String(localized: "Duration"))
                    }
                    if !night.drinks.isEmpty { drinks(night) }
                }
                .dsScreenColumn(top: DSSpacing.m)
            }
        } else {
            DSEmptyState(systemImage: "moon.zzz", title: String(localized: "This night is no longer available."))
                .frame(maxHeight: .infinity)
        }
    }

    private func header(_ night: FriendNightSummary) -> some View {
        HStack(spacing: DSSpacing.s) {
            DSAvatar(name: night.profile.username, colorHex: night.profile.avatarColor,
                     photoURL: night.profile.photoURL, size: .large)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "@\(night.profile.username)")
                    .dsText(.headline)
                if let ended = night.ended {
                    Text(ended)
                        .dsText(.footnote, color: DSColor.textSecondary)
                } else {
                    HStack(spacing: DSSpacing.xxs) {
                        LiveDot()
                        Text("Live")
                            .dsText(.footnote, weight: .semibold, color: DSColor.success)
                    }
                }
            }
            Spacer(minLength: DSSpacing.xs)
            if night.isLive {
                Text(BACFormat.text(night.bac))
                    .dsText(.largeTitle)
                    .monospacedDigit()
                    .foregroundStyle(IntoxicationStage.stage(for: night.bac).color)
            }
        }
    }

    /// The same BAC card as your own night. Before the first drink there is no curve to
    /// draw, so a quiet card instead of axes with nothing on them.
    @ViewBuilder
    private func chart(_ night: FriendNightSummary) -> some View {
        if let chart = night.chart {
            NightBACChartCard(data: chart)
        } else {
            DSEmptyState(systemImage: "waveform.path.ecg", title: String(localized: "No drinks yet"),
                         message: night.isLive ? String(localized: "Their BAC curve shows up after the first drink.")
                                               : String(localized: "This night ended without any drinks."))
                .frame(maxWidth: .infinity)
                .dsCard()
        }
    }

    private func drinks(_ night: FriendNightSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DSSectionLabel(String(localized: "Drinks"))
            DSListGroup {
                ForEach(night.drinks) { drink in
                    DSListRow(drink.name, size: .compact, leading: {
                        DSIconTile(systemName: drink.symbol, tint: DSColor.accent)
                    }, trailing: {
                        DSListValue(drink.time)
                    })
                }
            }
        }
    }
}
