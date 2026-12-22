import SwiftUI

/// One of a friend's shared nights on their profile: who and how long, the BAC (now, or
/// its peak), the night's curve, its drinks and the last one. The whole card opens the night.
struct FriendNightCard: View {
    let night: FriendNightSummary
    let open: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: DSSpacing.s) {
                header
                DSSparkline(values: night.curve.values, marks: night.curve.drinks,
                            from: night.curve.start, to: night.curve.end)
                chips
                if let lastDrink = night.lastDrink {
                    Label(lastDrink, systemImage: "clock")
                        .dsText(.footnote, color: DSColor.textSecondary)
                        .lineLimit(isStacked ? nil : 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
            .overlay {
                if night.isLive {
                    RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                        .strokeBorder(DSColor.success, lineWidth: DSSize.hairline)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(night.spoken)
        .accessibilityHint("Opens the night")
        .accessibilityAddTraits(.isButton)
    }

    /// At the accessibility text sizes the BAC goes under the name and the drinks one to a
    /// line, so neither is cut.
    private var isStacked: Bool { dynamicTypeSize.isAccessibilitySize }

    private var header: some View {
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xs))
            : AnyLayout(HStackLayout(spacing: DSSpacing.s))
        return layout {
            HStack(spacing: DSSpacing.s) {
                DSAvatar(name: night.profile.username, colorHex: night.profile.avatarColor,
                         photoURL: night.profile.photoURL)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "@\(night.profile.username)")
                        .dsText(.headline)
                    HStack(spacing: DSSpacing.xxs) {
                        if night.isLive { LiveDot() }
                        Text(night.status)
                            .dsText(.footnote, color: night.isLive ? DSColor.success : DSColor.textSecondary)
                    }
                }
                .lineLimit(isStacked ? nil : 1)
            }
            if !isStacked { Spacer(minLength: DSSpacing.xs) }
            VStack(alignment: isStacked ? .leading : .trailing, spacing: 0) {
                Text(BACFormat.text(night.bac))
                    .dsText(.title)
                    .monospacedDigit()
                    .foregroundStyle(IntoxicationStage.stage(for: night.bac).color)
                Text(night.isLive ? "BAC now" : "Peak")
                    .dsText(.caption, color: DSColor.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var chips: some View {
        if !night.chips.isEmpty {
            let layout = isStacked
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xxs))
                : AnyLayout(HStackLayout(spacing: DSSpacing.xxs))
            layout {
                ForEach(night.chips) { chip in
                    HStack(spacing: DSSpacing.xxs) {
                        if let symbol = chip.symbol {
                            Image(systemName: symbol)
                                .foregroundStyle(DSColor.accent)
                        }
                        Text(chip.text)
                    }
                    .dsText(.footnote, weight: .medium)
                    .lineLimit(1)
                    .padding(.horizontal, DSSpacing.xs)
                    .padding(.vertical, DSSpacing.xxs)
                    .background(DSColor.surfaceRaised, in: Capsule())
                }
            }
        }
    }
}
