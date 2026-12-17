import SwiftUI

/// What a post's stamp says, as of the photo: the drink they're on and which number it is,
/// when, how long they had been out, and the BAC when its owner shows it (the owner's pick,
/// the final stamp of direction A, 2026-12-17). Taken from the post, which carries the stamp
/// as it was at the shutter; a drink name lost with its deleted drink type comes from the
/// night's drinks up to the photo, which friends can read already.
struct PostStampRow {
    var drinkName: String?
    var drinkIcon: String?
    /// This photo's drink: 3 is "3rd". 0 before the first drink.
    var drinkNumber: Int
    var takenAt: Date
    /// From the night's start to the photo; nil when the start isn't known.
    var out: TimeInterval?
    /// Only on posts whose owner has "Show BAC on my photos" on.
    var bac: Double?

    init(drinkName: String?, drinkIcon: String?, drinkNumber: Int, takenAt: Date, out: TimeInterval?, bac: Double?) {
        self.drinkName = drinkName
        self.drinkIcon = drinkIcon
        self.drinkNumber = drinkNumber
        self.takenAt = takenAt
        self.out = out
        self.bac = bac
    }

    init(_ post: PhotoPost, night: SharedNight) {
        let latest = night.drinks.filter { $0.at <= post.takenAt }.max { $0.at < $1.at }
        self.init(drinkName: post.drinkName ?? (post.drinkNumber > 0 ? latest?.name : nil),
                  drinkIcon: post.drinkIcon ?? (post.drinkNumber > 0 ? latest?.icon : nil),
                  drinkNumber: post.drinkNumber, takenAt: post.takenAt,
                  out: post.takenAt.timeIntervalSince(night.startedAt), bac: post.bac)
    }

    /// A photo of mine on its way.
    init(_ post: QueuedPost) {
        let start = Date(timeIntervalSince1970: TimeInterval(post.startedAt) / 1000)
        self.init(drinkName: post.drinkName, drinkIcon: post.drinkIcon, drinkNumber: post.drinkNumber,
                  takenAt: post.takenAt, out: post.takenAt.timeIntervalSince(start), bac: post.bac)
    }

    var hasDrink: Bool { drinkNumber > 0 }

    /// "Margarita"; "No drinks yet" before the first; "Drink" for a drink type since deleted.
    var drinkValue: String {
        guard hasDrink else { return "No drinks yet" }
        if let drinkName, !drinkName.isEmpty { return drinkName }
        return "Drink"
    }

    /// "Drinking now" at the photo, or "Night just started", then when.
    func whenLine(_ time: String) -> String {
        (hasDrink ? "Drinking now" : "Night just started") + " · " + time
    }

    /// The drink's one-colour symbol; a moon before the first drink.
    var drinkSymbol: String {
        guard hasDrink, let drinkIcon else { return hasDrink ? "wineglass" : "moon.stars" }
        return FriendNightFormat.symbol(forIcon: drinkIcon)
    }

    /// "1st", "3rd", "9th", "22nd": which drink, in words the same size whatever the number.
    var ordinal: String {
        Self.ordinal(max(0, drinkNumber))
    }

    static func ordinal(_ n: Int) -> String {
        let suffix: String
        switch (n % 10, n % 100) {
        case (_, 11...13): suffix = "th"
        case (1, _): suffix = "st"
        case (2, _): suffix = "nd"
        case (3, _): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }

    /// "5 min", "2 h 08". nil when the start isn't known.
    var outValue: String? {
        guard let out else { return nil }
        let minutes = FriendNightFormat.wholeMinutes(max(0, out))
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h " + String(format: "%02d", minutes % 60)
    }

    /// "0.04 %".
    var bacValue: String? {
        bac.map { String(format: "%.2f %%", max(0, $0)) }
    }

    /// "Margarita, 3rd drink, out 2 hours 8 minutes, BAC 0.04 percent".
    var spokenText: String {
        var parts = [hasDrink ? "\(drinkValue), \(ordinal) drink" : "No drinks yet"]
        if let out {
            let minutes = FriendNightFormat.wholeMinutes(max(0, out))
            let hours = minutes / 60, rest = minutes % 60
            var time: [String] = []
            if hours > 0 { time.append(hours == 1 ? "1 hour" : "\(hours) hours") }
            if rest > 0 || hours == 0 { time.append(rest == 1 ? "1 minute" : "\(rest) minutes") }
            parts.append("out " + time.joined(separator: " "))
        }
        if let bac { parts.append(String(format: "BAC %.2f percent", max(0, bac))) }
        return parts.joined(separator: ", ")
    }
}

/// A post's stamp, the bottom of one card with the photo above it: the drink in a tile with
/// its name and "Drinking now · Sat 14 Dec, 23:48", a small "Tracksip", then three values
/// with their labels: which drink ("3rd", never bigger or coloured), the time out, and the
/// BAC in amber only when its owner shows it; without it two values and no empty gap. At
/// accessibility sizes the values stack.
struct PostStamp: View {
    let row: PostStampRow

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The photo above the stamp: rounded at the top, square where the stamp joins it.
    static let photoShape = UnevenRoundedRectangle(
        cornerRadii: RectangleCornerRadii(topLeading: DSRadius.card, bottomLeading: .zero,
                                          bottomTrailing: .zero, topTrailing: DSRadius.card),
        style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: .zero) {
            drink
                .padding(DSSpacing.m)
            Rectangle()
                .fill(DSColor.separator)
                .frame(height: DSSize.hairline)
            values
                .padding(.horizontal, DSSpacing.m)
                .padding(.vertical, DSSpacing.s)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.surface, in: UnevenRoundedRectangle(
            cornerRadii: RectangleCornerRadii(topLeading: .zero, bottomLeading: DSRadius.card,
                                              bottomTrailing: DSRadius.card, topTrailing: .zero),
            style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spokenText)
    }

    private var drink: some View {
        HStack(alignment: .top, spacing: DSSpacing.s) {
            Image(systemName: row.drinkSymbol)
                .dsText(.body, weight: .semibold)
                .foregroundStyle(DSColor.textPrimary)
                .frame(width: DSSize.touchTarget - DSSpacing.xxs, height: DSSize.touchTarget - DSSpacing.xxs)
                .background(DSColor.surfaceRaised, in: RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous))
            VStack(alignment: .leading, spacing: DSSpacing.xxs / 2) {
                // Its own line: only a very long name is cut, with "…".
                Text(row.drinkValue)
                    .dsText(.headline)
                    .foregroundStyle(DSColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(row.whenLine(row.takenAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)
                    .hour().minute())))
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: DSSpacing.xs)
            Text(verbatim: "Tracksip")
                .dsText(.footnote, weight: .bold)
                .foregroundStyle(DSColor.textPrimary)
                .fixedSize()
        }
    }

    private var values: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.s))
            : AnyLayout(HStackLayout(alignment: .center, spacing: DSSpacing.m))
        return layout {
            value(row.hasDrink ? row.ordinal : "–", label: "Drink", tint: DSColor.textPrimary, stacked: stacked)
            if let out = row.outValue {
                divider(stacked)
                value(out, label: "Out", tint: DSColor.textPrimary, stacked: stacked)
            }
            if let bac = row.bacValue {
                divider(stacked)
                value(bac, label: "BAC", tint: DSColor.accent, stacked: stacked)
            }
        }
    }

    /// A value over its small grey label.
    private func value(_ text: String, label: String, tint: Color, stacked: Bool) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.xxs / 2) {
            Text(text)
                .dsText(.title)
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(label)
                .dsText(.caption)
                .foregroundStyle(DSColor.textTertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: stacked ? nil : .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func divider(_ stacked: Bool) -> some View {
        if !stacked {
            Rectangle()
                .fill(DSColor.separator)
                .frame(width: DSSize.hairline, height: DSSize.touchTarget)
        }
    }
}
