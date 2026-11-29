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

    nonisolated static func text(drinkName: String?, drinkNumber: Int, bac: Double?) -> String {
        guard drinkNumber > 0, let name = drinkName else { return "Night just started" }
        var line = "\(name) · drink \(drinkNumber)"
        if let bac {
            line += " · " + String(format: "%.3f%%", bac)
        }
        return line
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
