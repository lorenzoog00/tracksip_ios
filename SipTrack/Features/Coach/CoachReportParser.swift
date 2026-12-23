import Foundation

/// One paragraph of a Coach report, or of a night's report or recovery brief from before
/// Coach, with the topic its heading names.
struct ParsedSection: Equatable {
    enum Kind: Equatable {
        case medical, nutrition, behavioral, overall, unknown
        // The old night report's and recovery brief's topics.
        case alcohol, tonight, tomorrow, nextTime, physiology, recovery, hydration

        /// The heading the screen shows for the topic.
        var title: String {
            switch self {
            case .medical: String(localized: "Health context")
            case .nutrition: String(localized: "Nutrition & metabolism")
            case .behavioral: String(localized: "Behavior")
            case .overall: String(localized: "Overall")
            case .unknown: String(localized: "Analysis")
            case .alcohol: String(localized: "Alcohol logged")
            case .tonight: String(localized: "Tonight")
            case .tomorrow: String(localized: "Tomorrow")
            case .nextTime: String(localized: "Next time")
            case .physiology: String(localized: "Physiology")
            case .recovery: String(localized: "Recovery")
            case .hydration: String(localized: "Hydration")
            }
        }

        var icon: String {
            switch self {
            case .medical: "stethoscope"
            case .nutrition: "leaf.fill"
            case .behavioral: "figure.walk"
            case .overall: "sparkles"
            case .unknown: "doc.text"
            case .alcohol: "chart.bar.fill"
            case .tonight: "moon.stars.fill"
            case .tomorrow: "sunrise.fill"
            case .nextTime: "brain.head.profile"
            case .physiology: "waveform.path.ecg"
            case .recovery: "cross.case.fill"
            case .hydration: "drop.fill"
            }
        }
    }

    let kind: Kind
    let body: String
}

/// Splits the text the server writes ("HEALTH CONTEXT: …" paragraphs, blank lines between)
/// into its sections. The server's text is not changed. A heading is the text before the
/// first colon when it is in capitals, as the server writes them, so a sentence such as
/// "You peaked at 1:30" stays whole.
enum CoachReportParser {
    private static let prefixes: [(String, ParsedSection.Kind)] = [
        ("HEALTH CONTEXT", .medical),
        ("MEDICAL ANALYSIS", .medical),
        ("NUTRITION & METABOLISM", .nutrition),
        ("NUTRITION AND METABOLISM", .nutrition),
        ("BEHAVIORAL INSIGHT", .behavioral),
        ("OVERALL SYNTHESIS", .overall),
        ("OVERALL COACH", .overall),
        // Legacy named professionals (backward compat)
        ("DR. REYES", .medical),
        ("SOFIA NAKAMURA", .nutrition),
        ("JAMES OKAFOR", .behavioral),
        // The night report and recovery brief from before Coach (`OldNightReport`).
        ("ALCOHOL LOGGED", .alcohol),
        ("TONIGHT", .tonight),
        ("TOMORROW", .tomorrow),
        ("NEXT TIME", .nextTime),
        ("GREAT CALL", .nextTime),
        ("IT COUNTS", .nextTime),
        ("KEEP IT UP", .physiology),
        ("BODY RESET", .physiology),
        ("RECOVERY", .recovery),
        ("HYDRATION", .hydration),
    ]

    /// With calories turned off, the nutrition section goes, and so does any sentence about
    /// them in the others.
    static func parse(_ text: String, showsCalories: Bool) -> [ParsedSection] {
        guard !showsCalories else { return parse(text) }
        return parse(CalorieText.removed(from: text)).filter { $0.kind != .nutrition }
    }

    static func parse(_ text: String) -> [ParsedSection] {
        text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { para -> ParsedSection in
                guard let colon = para.firstIndex(of: ":"), case let heading = para[..<colon],
                      heading == heading.uppercased() else {
                    return ParsedSection(kind: .unknown, body: para)
                }
                let body = para[para.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
                let kind = prefixes.first { heading.contains($0.0) }?.1 ?? .unknown
                return ParsedSection(kind: kind, body: body)
            }
    }
}
