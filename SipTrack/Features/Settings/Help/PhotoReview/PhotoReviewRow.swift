import Foundation

/// One pending item as the review screen draws it: the item, what the store is doing to it,
/// and the words and symbol worked out from them.
struct PhotoReviewRow: Identifiable, Equatable {
    /// The label over a photo that is not ready to approve. A failed one is drawn in red.
    struct Badge: Equatable {
        let text: String
        var isFailure = false
    }

    let item: PendingPhoto
    /// The action in flight: its button spins and the others wait.
    var running: PhotoReviewAction?
    /// Why the last action failed.
    var error: String?

    var id: String { item.id }

    /// `Breakfast · MX`.
    var detail: String {
        "\(item.kind.isEmpty ? String(localized: "Item") : item.kind.capitalized) · \(Self.countryLabel(item.countries))"
    }

    /// What the tile shows until the photo loads, or when there is none.
    var placeholderSymbol: String {
        item.isActivity ? "figure.walk" : "fork.knife"
    }

    /// Nil for a photo ready to approve.
    var badge: Badge? {
        switch item.photoStatus {
        case .ready where item.photoUrl != nil: nil
        case .generating: Badge(text: String(localized: "Generating"))
        case .failed: Badge(text: String(localized: "Photo failed"), isFailure: true)
        case .capped: Badge(text: String(localized: "No photo · daily cap"))
        case .ready, .unknown: Badge(text: String(localized: "No photo"))
        }
    }

    /// `MX`, `US, MX`, or `Everywhere` for the shared set.
    static func countryLabel(_ countries: [String]) -> String {
        if countries.isEmpty { return String(localized: "No country") }
        if countries.contains("*") { return String(localized: "Everywhere") }
        return countries.joined(separator: ", ")
    }
}
