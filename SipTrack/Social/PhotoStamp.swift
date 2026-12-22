import Foundation

/// The one-line "how your night is going" text: last drink, which number it is, and the BAC.
nonisolated struct PhotoStamp: Equatable {
    var drinkName: String?
    var drinkIcon: String?
    var drinkNumber: Int
    var bac: Double?

    var text: String {
        PhotoStamp.text(drinkName: drinkName, drinkNumber: drinkNumber, bac: bac)
    }

    /// `text` in three parts, so a layout can cut the drink name first and never the BAC:
    /// the name ("Margarita"), the rest of the drink part (" · drink 3") and the BAC
    /// ("0.061%", nil when not shown). Before the first drink: "Night just started", "", nil.
    var parts: (name: String, count: String, bac: String?) {
        guard drinkNumber > 0 else { return (String(localized: "Night just started"), "", nil) }
        return (drinkName ?? String(localized: "Drink"), String(localized: " · drink \(drinkNumber)"), bac.map { BACFormat.percent($0) })
    }

    /// The emoji in front of the stamp ("🍸 Margarita · drink 3"), nil before the first
    /// drink or without an icon.
    var glyph: String? {
        guard drinkNumber > 0, let drinkIcon else { return nil }
        return Self.glyph(forIcon: drinkIcon)
    }

    /// One emoji per kind of drink, from the drink type's icon name, as the spec draws the
    /// stamp. The app's own icon for cocktails is a fork and knife, which on a photo reads
    /// as food. Unknown and custom icons count as cocktails.
    nonisolated static func glyph(forIcon icon: String) -> String {
        switch icon {
        case "beer-outline", "beer": return "🍺"
        case "wine", "wine-outline", "wine-sharp": return "🍷"
        case "champagne", "sparkles": return "🥂"
        case "flask", "flask-outline": return "🥃"
        case "sunny", "cup": return "🍹"
        default: return "🍸"
        }
    }

    /// `text` as VoiceOver should say it.
    var spokenText: String {
        PhotoStamp.spokenText(drinkName: drinkName, drinkNumber: drinkNumber, bac: bac)
    }

    /// The last drink's name is nil when its drink type has been deleted; it reads
    /// "Drink" then. "Night just started" only before the first drink.
    nonisolated static func text(drinkName: String?, drinkNumber: Int, bac: Double?) -> String {
        guard drinkNumber > 0 else { return String(localized: "Night just started") }
        var line = String(localized: "\(drinkName ?? String(localized: "Drink")) · drink \(drinkNumber)")
        if let bac {
            line += " · " + BACFormat.percent(bac)
        }
        return line
    }

    /// "Margarita, drink 3, BAC 0.061 percent": commas for VoiceOver's pauses, and the
    /// BAC named and said as a percentage rather than "0.061%" read symbol by symbol.
    nonisolated static func spokenText(drinkName: String?, drinkNumber: Int, bac: Double?) -> String {
        guard drinkNumber > 0 else { return String(localized: "Night just started") }
        var line = String(localized: "\(drinkName ?? String(localized: "Drink")), drink \(drinkNumber)")
        if let bac {
            line += String(localized: ", BAC ") + BACFormat.spoken(bac)
        }
        return line
    }

    // MARK: Server limits

    /// `postNightPhoto` refuses a post whose stamp is out of these bounds.
    static let maxBAC = 0.6
    static let maxDrinkNameUTF16 = 60
    static let maxDrinkIconUTF16 = 40
    static let maxDrinkNumber = 999

    /// The stamp as the server accepts it. A BAC above `maxBAC` is a logging mistake, so it
    /// is left out (the post shows the stamp without a BAC); 0…0.6 is kept as is. The drink
    /// name and icon are cut on whole characters to their UTF-16 limits (what the server
    /// counts), so an emoji is never split; the drink number stops at 999.
    func clampedToServerLimits() -> PhotoStamp {
        PhotoStamp(
            drinkName: drinkName.flatMap { Self.truncated($0, utf16Limit: Self.maxDrinkNameUTF16) },
            drinkIcon: drinkIcon.flatMap { Self.truncated($0, utf16Limit: Self.maxDrinkIconUTF16) },
            drinkNumber: min(max(drinkNumber, 0), Self.maxDrinkNumber),
            bac: bac.flatMap { $0.isFinite && $0 >= 0 && $0 <= Self.maxBAC ? $0 : nil }
        )
    }

    /// `value` cut to at most `utf16Limit` UTF-16 code units, on whole characters; nil when
    /// not even the first character fits.
    static func truncated(_ value: String, utf16Limit: Int) -> String? {
        guard value.utf16.count > utf16Limit else { return value }
        var result = ""
        var used = 0
        for character in value {
            let units = String(character).utf16.count
            guard used + units <= utf16Limit else { break }
            result.append(character)
            used += units
        }
        return result.isEmpty ? nil : result
    }

    @MainActor
    static func make(
        eventId: String,
        entries: [DrinkEntry],
        drinkTypes: [DrinkType],
        bac: Double,
        showBAC: Bool
    ) -> PhotoStamp {
        let mine = entries.filter { $0.eventId == eventId }
        let last = mine.max { $0.timestamp < $1.timestamp }
        let type = last.flatMap { entry in drinkTypes.first { $0.id == entry.drinkTypeId } }
        let number = mine.reduce(0) { $0 + max(0, $1.quantity) }
        return PhotoStamp(
            drinkName: type?.name,
            drinkIcon: type?.icon,
            drinkNumber: number,
            bac: showBAC ? bac : nil
        )
    }
}
