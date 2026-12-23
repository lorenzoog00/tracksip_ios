import Foundation

/// The three lists of the Coach screen.
enum CoachTab: Hashable, CaseIterable {
    case weekly, monthly, comparison

    var title: String {
        switch self {
        case .weekly: String(localized: "Weekly")
        case .monthly: String(localized: "Monthly")
        case .comparison: String(localized: "Comparison")
        }
    }
}

/// One Coach report as the screen shows it: plain values, so the screen can be drawn
/// without app state.
struct CoachReportItem: Identifiable, Equatable {
    enum Status: Equatable {
        /// Asked for and not back yet.
        case writing
        /// The last try failed: the screen offers another.
        case failed
        case ready
    }

    /// A paragraph of the report under its topic.
    struct Section: Identifiable, Equatable {
        let id: Int
        let title: String
        let icon: String
        let body: String
    }

    /// One of the two nights a comparison is about.
    struct Night: Equatable {
        /// "Wedding · Sat 5"
        let title: String
        /// "0.094%", nil when the night is gone.
        let peak: String?
        /// "7 drinks · 5h 30m"
        let detail: String
    }

    let id: String
    /// "Nov 30 – Dec 6", "November 2026", "Wedding vs Night Out", or an old night report's
    /// "Wedding · Sat 5".
    let period: String
    let status: Status
    /// While it is being written, the menu offers Cancel instead of Delete.
    let canCancel: Bool
    /// The report's first sentence, read at a glance.
    let headline: String?
    /// The rest of its conclusion.
    let summary: String?
    /// The topics under "What stood out".
    let sections: [Section]
    /// A comparison's two nights, A then B. Empty for a weekly or monthly report.
    let nights: [Night]
}

/// Everything the Coach screen shows.
struct CoachSnapshot: Equatable {
    /// Off, the screen links to the setting that turns reports on.
    let reportsEnabled: Bool
    let weekly: [CoachReportItem]
    let monthly: [CoachReportItem]
    let comparisons: [CoachReportItem]

    /// Newest first.
    func reports(for tab: CoachTab) -> [CoachReportItem] {
        switch tab {
        case .weekly: weekly
        case .monthly: monthly
        case .comparison: comparisons
        }
    }

    func report(id: String) -> CoachReportItem? {
        (weekly + monthly + comparisons).first { $0.id == id }
    }
}

extension CoachSnapshot {
    /// What one night of a comparison adds up to: its drinks and its estimated peak.
    struct NightFacts {
        let drinks: Int
        let peak: Double
    }

    static func make(reports: [CoachReport], events: [NightEvent], generatingIds: Set<String>,
                     failedIds: Set<String>, showsCalories: Bool, reportsEnabled: Bool,
                     facts: (NightEvent) -> NightFacts) -> CoachSnapshot {
        func items(_ type: ReportType) -> [CoachReportItem] {
            reports.filter { $0.type == type }
                .sorted { $0.createdAt > $1.createdAt }
                .map { item(for: $0, events: events, generatingIds: generatingIds, failedIds: failedIds,
                            showsCalories: showsCalories, facts: facts) }
        }
        return CoachSnapshot(reportsEnabled: reportsEnabled, weekly: items(.weekly), monthly: items(.monthly),
                             comparisons: items(.comparison))
    }

    static func item(for report: CoachReport, events: [NightEvent], generatingIds: Set<String>,
                     failedIds: Set<String>, showsCalories: Bool,
                     facts: (NightEvent) -> NightFacts) -> CoachReportItem {
        let status: CoachReportItem.Status
        if generatingIds.contains(report.id) {
            status = .writing
        } else if failedIds.contains(report.id) {
            status = .failed
        } else if report.report == nil {
            status = .writing
        } else {
            status = .ready
        }
        let parsed = report.report.map { CoachReportParser.parse($0, showsCalories: showsCalories) } ?? []
        let body = CoachFormat.body(of: parsed)

        let period: String
        var nights: [CoachReportItem.Night] = []
        switch report.type {
        case .weekly:
            period = CoachFormat.week(start: report.periodStart, end: report.periodEnd)
        case .monthly:
            period = CoachFormat.month(report.periodStart)
        case .comparison:
            let pair = [report.eventAId, report.eventBId].map { id in id.flatMap { id in events.first { $0.id == id } } }
            period = CoachFormat.comparisonTitle(pair[0]?.displayName, pair[1]?.displayName)
            nights = pair.map { event in
                guard let event else { return CoachReportItem.Night(title: String(localized: "Deleted night"), peak: nil, detail: "—") }
                let found = facts(event)
                return CoachReportItem.Night(
                    title: CoachFormat.nightTitle(event.displayName, start: event.startTime),
                    peak: BACFormat.percent(found.peak),
                    detail: CoachFormat.nightDetail(drinks: found.drinks, start: event.startTime, end: event.endTime)
                )
            }
        }
        return CoachReportItem(id: report.id, period: period, status: status, canCancel: generatingIds.contains(report.id),
                               headline: body.headline, summary: body.summary, sections: body.sections,
                               nights: nights)
    }
}

/// How the Coach writes its dates and splits a report into a headline and its topics.
enum CoachFormat {
    /// "Nov 30 – Dec 6". The period ends at the start of the day after its last.
    static func week(start: Date, end: Date) -> String {
        let format = AppDates.formatter("MMM d")
        let last = Calendar.current.date(byAdding: .day, value: -1, to: end) ?? end
        return "\(format.string(from: start)) – \(format.string(from: last))"
    }

    /// "November 2026"
    static func month(_ start: Date) -> String {
        AppDates.formatter("MMMM yyyy").string(from: start)
    }

    /// "Wedding vs Night Out"; a night that is gone reads "Deleted night".
    static func comparisonTitle(_ a: String?, _ b: String?) -> String {
        String(localized: "\(a ?? String(localized: "Deleted night")) vs \(b ?? String(localized: "Deleted night"))")
    }

    /// "Wedding · Sat 5"
    static func nightTitle(_ name: String, start: Date) -> String {
        "\(name) · \(AppDates.formatter("EEE d").string(from: start))"
    }

    /// "7 drinks · 5h 30m"; a night still going has no length yet.
    static func nightDetail(drinks: Int, start: Date, end: Date?) -> String {
        let count = drinks == 1 ? String(localized: "1 drink") : String(localized: "\(drinks) drinks")
        guard let end else { return count }
        return "\(count) · \(NightFormat.duration(end.timeIntervalSince(start)))"
    }

    /// The first sentence of `text` and what follows it. A text of one sentence has no rest.
    /// A stop before a lowercase word ("3 U.S. standard drinks", "1 a.m. on") ends no sentence.
    static func firstSentence(of text: String) -> (sentence: String, rest: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            let next = trimmed.index(after: index)
            if ".!?".contains(trimmed[index]), next < trimmed.endIndex, trimmed[next].isWhitespace {
                // Never empty: `trimmed` ends in something other than a space.
                let rest = trimmed[next...].trimmingCharacters(in: .whitespacesAndNewlines)
                if rest.first?.isLowercase == false { return (String(trimmed[...index]), rest) }
            }
            index = next
        }
        return (trimmed, nil)
    }

    /// The conclusion (the overall section, else the first one) as a headline and a
    /// summary, and every other section as a topic.
    static func body(of sections: [ParsedSection])
        -> (headline: String?, summary: String?, sections: [CoachReportItem.Section]) {
        guard let lead = sections.firstIndex(where: { $0.kind == .overall }) ?? sections.indices.first else {
            return (nil, nil, [])
        }
        let split = firstSentence(of: sections[lead].body)
        let topics = sections.enumerated()
            .filter { $0.offset != lead }
            .map { CoachReportItem.Section(id: $0.offset, title: $0.element.kind.title, icon: $0.element.kind.icon,
                                           body: $0.element.body) }
        return (split.sentence.isEmpty ? nil : split.sentence, split.rest, topics)
    }
}
