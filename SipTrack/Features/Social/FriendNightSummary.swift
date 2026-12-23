import Foundation

/// A friend's shared night as its card and its screen say it, worked out once from a
/// `FeedItem` at `now`: only what `SharedNight` carries.
struct FriendNightSummary {
    /// "Beer ×3", or "+2" for the drinks past the first three.
    struct Chip: Equatable, Identifiable {
        let text: String
        /// The drink's SF Symbol; nil on "+2".
        let symbol: String?
        var id: String { text }
    }

    /// One drink of the night, in the order they were had.
    struct Drink: Equatable, Identifiable {
        let id: Int
        let name: String
        let symbol: String
        let time: String
    }

    let profile: FriendProfile
    let isLive: Bool
    /// The BAC now while live, else the night's peak.
    let bac: Double
    let peak: Double
    /// "Live · 2h 10m", or "Ended 5h ago · 4h 30m".
    let status: String
    /// "ended 5h ago", under the name on the night's screen; nil while live.
    let ended: String?
    let drinkCount: Int
    /// From the start to the end, the last drink, or now.
    let duration: String
    /// "Last: Margarita · 12m ago"; nil with no drinks.
    let lastDrink: String?
    /// At most three, most drunk first, then "+2".
    let chips: [Chip]
    let drinks: [Drink]
    /// The card's curve: the night so far, then where it's heading.
    let curve: NightCurve
    /// The night's full chart; nil with no drinks.
    let chart: NightBACChartData?
    /// What VoiceOver reads for the card.
    let spoken: String

    static let maxChips = 3

    init(_ item: FeedItem, now: Date) {
        let night = item.night
        let live = night.isLive(now: now)
        let ended = night.endedAt ?? night.lastDrinkAt
        let data = NightBACChartData(shared: night, now: now)
        profile = item.profile
        isLive = live
        bac = live ? night.bac(at: now) : night.peakBAC
        peak = night.peakBAC
        drinkCount = night.drinkCount
        status = FriendNightPeek.status(night, now: now, withLength: true)
        self.ended = live ? nil : String(localized: "ended \(FriendNightFormat.ago(now.timeIntervalSince(ended)))")
        let endpoint = night.endedAt ?? (live ? now : night.lastDrinkAt)
        duration = FriendNightFormat.duration(endpoint.timeIntervalSince(night.startedAt))
        lastDrink = night.drinks.max(by: { $0.at < $1.at }).map {
            String(localized: "Last: \($0.name) · \(FriendNightFormat.ago(now.timeIntervalSince($0.at)))")
        }
        chips = Self.chips(night.drinks)
        drinks = night.drinks.enumerated().map {
            Drink(id: $0.offset, name: $0.element.name, symbol: FriendNightFormat.symbol(forIcon: $0.element.icon),
                  time: NightReview.time($0.element.at))
        }
        curve = NightCurve(values: (data.history + data.projection.dropFirst()).map { (date: $0.date, value: $0.bac) },
                           drinks: night.drinks.map(\.at), start: data.start, end: data.end)
        chart = night.drinks.isEmpty ? nil : data
        let who = "@\(item.profile.username)"
        let value = BACFormat.text(bac)
        let count = FriendNightFormat.drinkLabel(night.drinkCount)
        spoken = live
            ? String(localized: "\(who), live, BAC \(value), \(count), \(FriendNightFormat.duration(now.timeIntervalSince(night.startedAt)))")
            : String(localized: "\(who), peak \(value), \(count), \(self.ended ?? "")")
    }

    /// The first three of `DrinkSummary.chips`, then how many more.
    static func chips(_ drinks: [SharedDrink]) -> [Chip] {
        let all = DrinkSummary.chips(drinks)
        let shown = all.prefix(maxChips).map {
            Chip(text: $0.count == 1 ? $0.name : "\($0.name) ×\($0.count)",
                 symbol: FriendNightFormat.symbol(forIcon: $0.icon))
        }
        let hidden = all.count - shown.count
        return hidden > 0 ? shown + [Chip(text: "+\(hidden)", symbol: nil)] : shown
    }
}
