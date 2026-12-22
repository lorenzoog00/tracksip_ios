import Foundation

enum ReportType: String, Codable {
    case weekly     = "weekly"
    case monthly    = "monthly"
    case comparison = "comparison"
}

struct CoachReport: Codable, Identifiable, Hashable {
    var id: String
    var type: ReportType
    var periodStart: Date
    var periodEnd: Date
    var report: String?
    var createdAt: Date
    var eventAId: String?
    var eventBId: String?
}

// MARK: - Night Recovery

/// How hard an old recovery brief judged the morning after. Kept so stored briefs still decode.
enum RecoverySeverity: String, Codable {
    case mild, moderate, rough
}

/// A night's recovery brief from before the morning plan. A pending one has no report.
struct NightRecovery: Codable, Identifiable {
    var id: String
    var severity: RecoverySeverity
    var report: String?
    var createdAt: Date
}
