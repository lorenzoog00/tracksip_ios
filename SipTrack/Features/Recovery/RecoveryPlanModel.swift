import Foundation

/// A night's morning plan as its screen shows it: every line worded, every tick known.
struct RecoveryPlanModel: Equatable {
    /// One thing to do and tick off.
    struct Item: Identifiable, Equatable {
        /// Where its tick is kept (`MorningPlanDisplay.tickKey`).
        let id: String
        let title: String
        let detail: String
        let picture: Picture
        let isTicked: Bool
    }

    /// A remedy's symbol, or a breakfast or activity photo over its symbol while it is missing.
    enum Picture: Equatable {
        case symbol(String)
        case photo(URL?, placeholder: String)
    }

    /// Right now, breakfast or today: a label over a group of items, and a line under it.
    struct Section: Identifiable, Equatable {
        var id: String { title }
        let title: String
        let items: [Item]
        let note: String?
    }

    let label: String
    /// Heavy nights: the label is red.
    let isRecoveryMode: Bool
    let symptoms: [String]
    let headline: String
    let sections: [Section]
    let skip: PlanSkip?
    let safetyLines: [String]

    static func make(_ record: MorningRecord, ticked: Set<String>) -> RecoveryPlanModel {
        let plan = record.plan
        let firstFood = MorningPlanDisplay.isFirstFood(severity: record.severity, symptoms: record.symptoms)
        func item(_ key: String, _ title: String, _ detail: String, _ picture: Picture) -> Item {
            let id = MorningPlanDisplay.tickKey(eventId: record.id, item: key)
            return Item(id: id, title: title, detail: detail, picture: picture, isTicked: ticked.contains(id))
        }
        func photo(_ photo: PlanPhotoItem, _ symbol: String) -> Item {
            item(photo.itemId, photo.name, photo.why, .photo(photo.photoUrl, placeholder: symbol))
        }
        var sections: [Section] = []
        if !plan.rightNow.isEmpty {
            sections.append(Section(title: String(localized: "Right now"), items: plan.rightNow.map {
                item($0.title, $0.title, $0.why, .symbol($0.symbolName))
            }, note: nil))
        }
        sections.append(Section(
            title: MorningPlanDisplay.breakfastTitle(when: plan.breakfast.when, firstFood: firstFood),
            items: [photo(plan.breakfast, "fork.knife")],
            note: plan.fallback.map { MorningPlanDisplay.fallbackLine(title: $0.title, firstFood: firstFood) }))
        if !plan.activities.isEmpty {
            sections.append(Section(title: String(localized: "Today"), items: plan.activities.map { photo($0, "sun.max.fill") },
                                    note: nil))
        }
        return RecoveryPlanModel(
            label: MorningPlanDisplay.label(severity: record.severity),
            isRecoveryMode: MorningPlanDisplay.isRecoveryMode(severity: record.severity),
            symptoms: record.symptoms.map { "\($0.emoji) \($0.label)" },
            headline: plan.headline, sections: sections, skip: plan.skip,
            safetyLines: MorningPlanDisplay.safetyLines(record.safety))
    }
}

/// The plan's ticks, kept on the phone only: one `UserDefaults` flag per item, under
/// `MorningPlanDisplay.tickKey`.
enum RecoveryPlanTicks {
    /// Every item of the night that is ticked.
    static func load(eventId: String, from defaults: UserDefaults = .standard) -> Set<String> {
        let prefix = MorningPlanDisplay.tickKey(eventId: eventId, item: "")
        return Set(defaults.dictionaryRepresentation().compactMap { key, value in
            key.hasPrefix(prefix) && (value as? Bool) == true ? key : nil
        })
    }

    /// Flips one item, saves it and returns the new set.
    static func toggle(_ key: String, in ticked: Set<String>, defaults: UserDefaults = .standard) -> Set<String> {
        var next = ticked
        let isOn = next.insert(key).inserted
        if !isOn { next.remove(key) }
        defaults.set(isOn, forKey: key)
        return next
    }
}
