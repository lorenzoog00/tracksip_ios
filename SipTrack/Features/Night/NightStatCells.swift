import Foundation

/// One number of a night's grid (`DSStatCell`): the same cell, worked out the same way, on
/// the night in progress and on the night's Summary.
struct NightStatCell: Identifiable, Equatable {
    let id: String
    let value: String
    let label: String
    var tone: DSStatTone = .neutral
}

/// The cells both screens share, from one `NightReview`. A night in progress is reviewed up
/// to now, so for the same logs at the same moment the two screens show the same numbers.
enum NightStatCells {
    /// Drinks, length and water first; then calories, standard drinks and the pace, when the
    /// night has them.
    static func common(_ review: NightReview) -> [NightStatCell] {
        let drinks = review.drinkCount
        var cells = [
            NightStatCell(id: "drinks", value: "\(drinks)", label: drinks == 1 ? "Drink" : "Drinks"),
            NightStatCell(id: "duration", value: NightFormat.duration(review.end.timeIntervalSince(review.event.startTime)),
                          label: "Duration"),
            NightStatCell(id: "water", value: "\(review.waters.count)", label: "Water", tone: .water),
        ]
        if review.showsCalories && review.calories > 0 {
            cells.append(NightStatCell(id: "calories", value: "\(Int(review.calories))", label: "Calories"))
        }
        if drinks > 0 {
            cells.append(NightStatCell(id: "standard", value: String(format: "%.1f", review.standardDrinks),
                                       label: "Standard drinks"))
        }
        if let minutes = review.minutesPerDrink {
            cells.append(NightStatCell(id: "pace", value: NightFormat.duration(minutes * 60), label: "Per drink"))
        }
        return cells
    }
}
