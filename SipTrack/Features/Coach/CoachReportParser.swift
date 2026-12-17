import Foundation

/// One paragraph of a Coach report, with the topic its heading names.
struct ParsedSection: Equatable {
    enum Kind: Equatable {
        case medical, nutrition, behavioral, overall, unknown

        /// The heading the screen shows for the topic.
        var title: String {
            switch self {
            case .medical: "Health context"
            case .nutrition: "Nutrition & metabolism"
            case .behavioral: "Behavior"
            case .overall: "Overall"
            case .unknown: "Analysis"
            }
        }

        var icon: String {
            switch self {
            case .medical: "stethoscope"
            case .nutrition: "leaf.fill"
            case .behavioral: "figure.walk"
            case .overall: "sparkles"
            case .unknown: "doc.text"
            }
        }
    }

    let kind: Kind
    let body: String
}

/// Splits the text the server writes ("HEALTH CONTEXT: …" paragraphs, blank lines between)
/// into its sections. The server's text is not changed.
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
                guard let colonRange = para.range(of: ":") else {
                    return ParsedSection(kind: .unknown, body: para)
                }
                let prefix = String(para[para.startIndex..<colonRange.lowerBound]).uppercased()
                let body = String(para[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                let kind = prefixes.first { prefix.contains($0.0) }?.1 ?? .unknown
                return ParsedSection(kind: kind, body: body)
            }
    }
}
