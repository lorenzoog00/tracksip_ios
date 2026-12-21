import Foundation

/// What the drink form holds while it is being filled in, as typed.
struct DrinkFormValues: Equatable {
    var name: String
    var volume: String
    var abv: String
    var calories: String
    var minutes: String
    /// An SF Symbol from `icons`.
    var icon: String
    /// "#RRGGBB" from `swatches`, or nil for the icon's own colour.
    var colorHex: String?

    /// A new drink starts from a can of beer; one being edited, from what it has.
    init(existing: DrinkType?, suggestedName: String = "") {
        name = existing?.name ?? suggestedName
        volume = existing.map { "\(Int($0.defaultVolumeMl))" } ?? "355"
        abv = existing.map { String(format: "%.1f", $0.defaultAbv) } ?? "5.0"
        calories = existing.map { "\(Int($0.caloriesPerServing))" } ?? "150"
        minutes = "\(existing?.effectiveDrinkingMinutes ?? 20)"
        icon = existing?.sfSymbol ?? "cup.and.saucer.fill"
        colorHex = existing?.colorHex
    }

    var isValid: Bool {
        !name.isEmpty
            && Double(volume) != nil
            && Double(abv) != nil
            && Double(calories) != nil
            && (Int(minutes) ?? 0) > 0
    }

    /// The drink to save.
    func drinkType(id: String, isPreset: Bool) -> DrinkType {
        DrinkType(
            id: id,
            name: name,
            defaultVolumeMl: Double(volume) ?? 355,
            defaultAbv: Double(abv) ?? 5.0,
            caloriesPerServing: Double(calories) ?? 150,
            isPreset: isPreset,
            icon: Self.internalIcon(from: icon),
            colorHex: colorHex,
            defaultDrinkingDurationMinutes: Int(minutes).flatMap { $0 > 0 ? $0 : nil }
        )
    }

    /// Fills the form in from a lookup or a drink already in the list.
    mutating func apply(_ result: DrinkLookupResult) {
        name = result.name
        volume = "\(Int(result.volumeMl.rounded()))"
        abv = String(format: "%.1f", result.abv)
        calories = "\(Int(result.calories.rounded()))"
        minutes = "\(result.minutes)"
        icon = DrinkLookup.sfSymbol(for: result.category)
    }

    /// What the form says under the lookup after it filled itself in.
    static func lookupNote(copiedFrom: String?, quantity: Int, lookupsLeft: Int?) -> String {
        var lines = [copiedFrom.map { "Copied from your “\($0)”. No lookup used." }
            ?? "Estimated — check the numbers below before saving."]
        if quantity > 1 {
            // The form creates a drink, it does not log one, so saying this is the honest
            // thing to do rather than quietly logging servings the user never tapped.
            lines.append("You said \(quantity) servings — tap the drink that many times to log them.")
        }
        if let left = lookupsLeft, copiedFrom == nil {
            lines.append(left == 1 ? "1 autofill left this month." : "\(left) autofills left this month.")
        }
        return lines.joined(separator: " ")
    }

    /// The icons a drink can take, each with the name the drink stores for it and the one
    /// VoiceOver reads.
    static let iconNames: [(symbol: String, stored: String, name: String)] = [
        ("mug.fill", "beer-outline", "Beer mug"), ("wineglass.fill", "wine", "Wine glass"),
        ("wineglass", "wine-sharp", "Empty wine glass"), ("sparkles", "sparkles", "Sparkling"),
        ("flask.fill", "flask-outline", "Shot"), ("flask", "flask", "Empty shot"),
        ("drop.fill", "water", "Drop"), ("leaf.fill", "leaf", "Leaf"), ("snowflake", "snow", "Ice"),
        ("sun.max.fill", "sunny", "Sun"), ("cup.and.saucer.fill", "cup", "Cup"),
        ("fork.knife", "restaurant", "Food"),
    ]

    static var icons: [String] { iconNames.map(\.symbol) }

    /// The colours a drink can take: its own data, stored as "#RRGGBB".
    static let swatches: [(hex: String, name: String)] = [
        ("#F0A830", "Amber"), ("#C0392B", "Red"), ("#F1C40F", "Yellow"),
        ("#2ED573", "Lime"), ("#40AAFF", "Blue"), ("#9B59B6", "Violet"),
        ("#FF6348", "Orange"), ("#FF6B81", "Pink"), ("#ECF0F1", "Silver"),
        ("#1ABC9C", "Teal"), ("#E67E22", "Copper"), ("#8E44AD", "Purple"),
    ]

    /// The name the drink stores for an icon of `icons`.
    static func internalIcon(from sfSymbol: String) -> String {
        iconNames.first { $0.symbol == sfSymbol }?.stored ?? "cup"
    }
}
