import SwiftUI

/// The words of a post's stamp, in the owner's wording (2026-12-17): "Drink 4", "Out 2:04",
/// "0.05 BAC", read aloud in full words.
nonisolated enum PostStampFormat {
    /// "4": the label "Drink" goes before it.
    static func drink(_ number: Int) -> String {
        "\(max(0, number))"
    }

    /// "2:04", "0:15": hours and minutes; the label "Out" goes before it.
    static func out(_ interval: TimeInterval) -> String {
        let minutes = FriendNightFormat.wholeMinutes(max(0, interval))
        return "\(minutes / 60):" + String(format: "%02d", minutes % 60)
    }

    /// "0.05": floored, so it never reads the next level early (0.049 is 0.04, Buzzed).
    static func bac(_ value: Double) -> String {
        BACText.friendly(value)
    }

    /// "2h 04m", "40m": how long out, beside the stamp's ring.
    static func outShort(_ interval: TimeInterval) -> String {
        let minutes = FriendNightFormat.wholeMinutes(max(0, interval))
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h " + String(format: "%02dm", minutes % 60)
    }

    /// "Drink 4 · 2h 04m", under the stamp's level; a part not known is left out.
    static func drinkAndOut(number: Int, out: TimeInterval?) -> String {
        var parts: [String] = []
        if number > 0 { parts.append("Drink \(number)") }
        if let out { parts.append(outShort(out)) }
        return parts.joined(separator: " · ")
    }

    /// "Margarita"; "Drink" for a drink type since deleted; "No drinks yet" before the first.
    static func drinkName(_ name: String?, number: Int) -> String {
        guard number > 0 else { return "No drinks yet" }
        if let name, !name.isEmpty { return name }
        return "Drink"
    }

    /// "Drinking now · Sat 14 Dec, 23:48", or "Night just started · …" before the first drink.
    static func when(_ time: String, number: Int) -> String {
        (number > 0 ? "Drinking now" : "Night just started") + " · " + time
    }

    /// "Margarita, drink 4, out 2 hours 4 minutes, 0.05 BAC, Tipsy". On the main actor, where
    /// the level table lives.
    @MainActor static func spoken(name: String?, number: Int, out: TimeInterval?, bac: Double?) -> String {
        var parts = [number > 0 ? "\(drinkName(name, number: number)), drink \(number)" : drinkName(name, number: number)]
        if let out { parts.append("out " + spokenDuration(out)) }
        if let bac { parts.append("\(self.bac(bac)) BAC, \(IntoxicationStage.stage(for: bac).name)") }
        return parts.joined(separator: ", ")
    }

    /// "2 hours 4 minutes", "1 hour", "15 minutes".
    static func spokenDuration(_ interval: TimeInterval) -> String {
        let minutes = FriendNightFormat.wholeMinutes(max(0, interval))
        let hours = minutes / 60, rest = minutes % 60
        var words: [String] = []
        if hours > 0 { words.append(hours == 1 ? "1 hour" : "\(hours) hours") }
        if rest > 0 || hours == 0 { words.append(rest == 1 ? "1 minute" : "\(rest) minutes") }
        return words.joined(separator: " ")
    }
}

/// What a post's stamp says, as of the photo. Taken from the post, which carries the stamp as
/// it was at the shutter; a drink name lost with its deleted drink type comes from the night's
/// drinks up to the photo, which friends can read already.
nonisolated struct PostStampRow: Equatable {
    var drinkName: String?
    var drinkIcon: String?
    /// This photo's drink: "Drink 4". 0 before the first drink.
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

    @MainActor var spokenText: String {
        PostStampFormat.spoken(name: drinkName, number: drinkNumber, out: out, bac: bac)
    }
}

/// A post's stamp, the bottom of one card with the photo above it (the owner's pick): the
/// drink in a tile with its name and "Drinking now · Sat 14 Dec, 23:48". Under it, when the
/// post's owner shows the BAC, R1's mini ring with "0.04 · Buzzed" (the word in the level's
/// colour) and "Drink 4 · 2h 04m"; otherwise "Drink 4  Out 2:04". The drink number never
/// grows or takes a colour.
struct PostStamp: View {
    let row: PostStampRow

    /// The photo above the stamp: rounded at the top, square where the stamp joins it.
    static let photoShape = UnevenRoundedRectangle(
        cornerRadii: RectangleCornerRadii(topLeading: DSRadius.card, bottomLeading: .zero,
                                          bottomTrailing: .zero, topTrailing: DSRadius.card),
        style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            drink
            if let bac = row.bac {
                level(bac)
            } else {
                stats
            }
        }
        .padding(DSSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.surface, in: UnevenRoundedRectangle(
            cornerRadii: RectangleCornerRadii(topLeading: .zero, bottomLeading: DSRadius.card,
                                              bottomTrailing: DSRadius.card, topTrailing: .zero),
            style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spokenText)
    }

    private var drink: some View {
        HStack(alignment: .center, spacing: DSSpacing.s) {
            Image(systemName: symbol)
                .dsText(.body, weight: .semibold)
                .foregroundStyle(DSColor.textPrimary)
                .frame(width: DSSize.iconButton, height: DSSize.iconButton)
                .background(DSColor.surfaceRaised, in: RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous))
            VStack(alignment: .leading, spacing: .zero) {
                // Its own line: only a very long name is cut, with "…".
                Text(PostStampFormat.drinkName(row.drinkName, number: row.drinkNumber))
                    .dsText(.headline)
                    .foregroundStyle(DSColor.textPrimary)
                    .lineLimit(1)
                Text(PostStampFormat.when(row.takenAt.formatted(.dateTime.weekday(.abbreviated).day()
                    .month(.abbreviated).hour().minute()), number: row.drinkNumber))
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: .zero)
        }
    }

    /// The BAC in its ring (Apple Fitness's day rings, on a dark disc), beside it the level and
    /// the drink and time out; the words wrap at large text sizes, the ring keeps its size.
    private func level(_ bac: Double) -> some View {
        let stage = IntoxicationStage.stage(for: bac)
        let facts = PostStampFormat.drinkAndOut(number: row.drinkNumber, out: row.out)
        return HStack(spacing: DSSpacing.s) {
            BACRing(bac: bac, size: .stamp)
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text("\(PostStampFormat.bac(bac)) · \(Text(stage.name).foregroundStyle(stage.color))")
                    .dsText(.headline)
                    .foregroundStyle(DSColor.textPrimary)
                if !facts.isEmpty {
                    Text(facts)
                        .dsText(.footnote, weight: .semibold)
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: .zero)
        }
    }

    /// One line; at large text sizes the facts that don't fit go under the others.
    private var stats: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DSSpacing.l) { statItems }
            VStack(alignment: .leading, spacing: DSSpacing.xxs) { statItems }
        }
    }

    @ViewBuilder
    private var statItems: some View {
        if row.hasDrink {
            DSStatInline("Drink", value: PostStampFormat.drink(row.drinkNumber))
        }
        if let out = row.out {
            DSStatInline("Out", value: PostStampFormat.out(out))
        }
    }

    /// The drink's one-colour symbol; a moon before the first drink.
    private var symbol: String {
        guard row.hasDrink else { return "moon.stars" }
        return row.drinkIcon.map { FriendNightFormat.symbol(forIcon: $0) } ?? "wineglass"
    }
}
