import SwiftUI

/// Over the glass on a driving night past its limit: do not drive, and for about how long.
struct DriveWarningBanner: View {
    let bac: Double
    /// Until the night is under the limit for good (`NightStore.hoursToDrive`).
    let hoursToDrive: Double

    var body: some View {
        let countdown = DriveCountdown(hoursRemaining: hoursToDrive)
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DSSpacing.xs) {
                    heading
                    Spacer(minLength: DSSpacing.xs)
                    level
                }
                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    heading
                    level
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: DSSpacing.s) {
                    time(countdown)
                    Spacer(minLength: 0)
                    caption.multilineTextAlignment(.trailing)
                }
                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    time(countdown)
                    caption
                }
            }
        }
        .padding(DSSpacing.m)
        .frame(maxWidth: .infinity)
        .background(DSColor.danger.opacity(0.1), in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
            .strokeBorder(DSColor.danger.opacity(0.35), lineWidth: DSSize.hairline))
        .padding(.horizontal, DSSpacing.m)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Do not drive. About \(countdown.spokenText) until below the limit.")
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: DSSpacing.xs) {
            Image(systemName: "car.fill")
            Text("Do not drive")
                .fixedSize(horizontal: false, vertical: true)
        }
        .dsText(.headline, weight: .bold, color: DSColor.danger)
    }

    private var level: some View {
        Text(BACFormat.percent(bac))
            .dsNumber(.body, weight: .medium, color: DSColor.danger.opacity(0.6))
            .lineLimit(1)
    }

    /// "1h 20m", the numbers large.
    private func time(_ countdown: DriveCountdown) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: DSSpacing.xxs / 2) {
            if countdown.hours > 0 {
                Text("\(countdown.hours)").dsNumber(.display, weight: .bold)
                Text("h").dsText(.title, weight: .medium)
                    .padding(.trailing, DSSpacing.xs)
            }
            Text("\(countdown.minutes)").dsNumber(.display, weight: .bold)
            Text("m").dsText(.title, weight: .medium)
        }
        .foregroundStyle(DSColor.danger)
    }

    private var caption: some View {
        Text("estimated time\nbelow limit")
            .dsText(.body, color: DSColor.danger.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Over the dial once the BAC has reached the night's ceiling.
struct TargetBACBanner: View {
    let bac: Double
    let target: Double

    var body: some View {
        HStack(spacing: DSSpacing.s) {
            Image(systemName: "target")
                .dsText(.title, weight: .semibold, color: DSColor.accent)
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text("You've reached your ceiling")
                    .dsText(.headline, color: DSColor.textPrimary)
                Text("\(Text(BACFormat.percent(bac)).foregroundStyle(DSColor.accent)) · ceiling \(BACFormat.percent(target, .limit))")
                    .dsText(.body, color: DSColor.textTertiary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(DSSpacing.m)
        .frame(maxWidth: .infinity)
        .background(DSColor.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
            .strokeBorder(DSColor.accent.opacity(0.3), lineWidth: DSSize.hairline))
        .padding(.horizontal, DSSpacing.m)
    }
}

/// "Beer added to your night", or a glass of water, with Undo, over the top of the night
/// screen for a few seconds.
struct NightAddedToast: View {
    let symbol: String
    let tint: Color
    let title: String
    let message: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: DSSpacing.s) {
            Image(systemName: symbol)
                .dsText(.title, weight: .semibold, color: tint)
                .dynamicTypeSize(.large)
                .frame(width: DSSize.avatar, height: DSSize.avatar)
                .background(tint.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: DSSpacing.xxs / 2) {
                Text(title)
                    .dsText(.headline, weight: .bold, color: DSColor.textPrimary)
                Text(message)
                    .dsText(.body, color: DSColor.textSecondary)
            }
            Spacer(minLength: DSSpacing.xs)
            Button("Undo", action: onUndo)
                .buttonStyle(.dsPill)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .background {
            let shape = RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
            shape.fill(.ultraThinMaterial)
            shape.fill(tint.opacity(0.12))
            shape.strokeBorder(tint.opacity(0.35), lineWidth: DSSize.hairline)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.top, DSSpacing.xs)
    }
}
