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

    /// "Margarita"; "Drink" for a drink type since deleted; "No drinks yet" before the first.
    static func drinkName(_ name: String?, number: Int) -> String {
        guard number > 0 else { return String(localized: "No drinks yet") }
        if let name, !name.isEmpty { return name }
        return String(localized: "Drink")
    }

    /// "Drinking now · Sat 14 Dec, 23:48", or "Night just started · …" before the first drink.
    static func when(_ time: String, number: Int) -> String {
        (number > 0 ? String(localized: "Drinking now") : String(localized: "Night just started")) + " · " + time
    }

    /// "Margarita, drink 4, out 2 hours 4 minutes, 0.05 BAC, Tipsy". On the main actor, where
    /// the level table lives.
    @MainActor static func spoken(name: String?, number: Int, out: TimeInterval?, bac: Double?) -> String {
        var parts = [number > 0 ? String(localized: "\(drinkName(name, number: number)), drink \(number)") : drinkName(name, number: number)]
        if let out { parts.append(String(localized: "out \(spokenDuration(out))")) }
        if let bac { parts.append(String(localized: "\(BACFormat.text(bac, .glance)) BAC, \(IntoxicationStage.stage(for: bac).name)")) }
        return parts.joined(separator: ", ")
    }

    /// "2 hours 4 minutes", "1 hour", "15 minutes".
    static func spokenDuration(_ interval: TimeInterval) -> String {
        let minutes = FriendNightFormat.wholeMinutes(max(0, interval))
        let hours = minutes / 60, rest = minutes % 60
        var words: [String] = []
        if hours > 0 { words.append(hours == 1 ? String(localized: "1 hour") : String(localized: "\(hours) hours")) }
        if rest > 0 || hours == 0 { words.append(rest == 1 ? String(localized: "1 minute") : String(localized: "\(rest) minutes")) }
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
/// drink in a tile with its name and "Drinking now · Sat 14 Dec, 23:48", then "Drink 4  Out 2:04
/// 0.05 BAC" in one line. When the post's owner shows the BAC, the stamp names the level in a
/// pill of its colour ("Tipsy") and takes a tint of it, so the card reads at a glance
/// (American Airlines' status pill, The Outsiders' tinted readiness, Noom's level tags). The
/// drink number never grows or takes a colour.
struct PostStamp: View {
    let row: PostStampRow

    /// The photo above the stamp: rounded at the top, square where the stamp joins it.
    static let photoShape = UnevenRoundedRectangle(
        cornerRadii: RectangleCornerRadii(topLeading: DSRadius.card, bottomLeading: .zero,
                                          bottomTrailing: .zero, topTrailing: DSRadius.card),
        style: .continuous)

    var body: some View {
        let shape = UnevenRoundedRectangle(
            cornerRadii: RectangleCornerRadii(topLeading: .zero, bottomLeading: DSRadius.card,
                                              bottomTrailing: DSRadius.card, topTrailing: .zero),
            style: .continuous)
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            drink
            stats
        }
        .padding(DSSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                shape.fill(DSColor.surface)
                // The level's tint over the surface, strongest by the pill.
                if let stage {
                    shape.fill(LinearGradient(colors: [stage.color.opacity(0.22), stage.color.opacity(0.06)],
                                              startPoint: .topTrailing, endPoint: .bottomLeading))
                }
            }
        }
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
            if let stage {
                LevelPill(stage: stage)
            }
        }
    }

    /// The level of the photo's BAC; nil when its owner hides the BAC.
    private var stage: IntoxicationStage? {
        row.bac.map { IntoxicationStage.stage(for: $0) }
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
            DSStatInline(String(localized: "Drink"), value: PostStampFormat.drink(row.drinkNumber))
        }
        if let out = row.out {
            DSStatInline(String(localized: "Out"), value: PostStampFormat.out(out))
        }
        if let bac = row.bac {
            DSStatInline("BAC", value: BACFormat.text(bac, .glance), order: .valueFirst)
        }
    }

    /// The drink's one-colour symbol; a moon before the first drink.
    private var symbol: String {
        guard row.hasDrink else { return "moon.stars" }
        return row.drinkIcon.map { FriendNightFormat.symbol(forIcon: $0) } ?? "wineglass"
    }
}

/// A level's name in a pill of its colour: "Tipsy", "Buzzed". Dark words on it, white on Danger.
struct LevelPill: View {
    let stage: IntoxicationStage

    var body: some View {
        Text(stage.name)
            .dsText(.footnote, weight: .bold)
            .foregroundStyle(stage.onColor)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, DSSpacing.xs)
            .padding(.vertical, DSSpacing.xxs)
            .background(stage.color, in: Capsule())
    }
}
