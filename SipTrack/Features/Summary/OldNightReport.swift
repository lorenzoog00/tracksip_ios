import Foundation

/// A night's report and recovery brief from before Coach, as a Coach report: the same parser
/// and the same page. Nothing writes them any more, but the nights that have one keep it.
enum OldNightReport {
    /// The report's sections, then the brief's. A brief is one paragraph without a heading
    /// (or, earliest, "RECOVERY:" and "HYDRATION:" ones), so an unheaded one is its recovery.
    /// A brief the server has not written yet reads as still being written.
    static func item(night: NightEvent, brief: NightRecovery?, showsCalories: Bool) -> CoachReportItem {
        let report = night.aiReport.map { CoachReportParser.parse($0, showsCalories: showsCalories) } ?? []
        let recovery = (brief?.report).map { CoachReportParser.parse($0, showsCalories: showsCalories) } ?? []
        let sections = report + recovery.map { $0.kind == .unknown ? ParsedSection(kind: .recovery, body: $0.body) : $0 }
        let body = CoachFormat.body(of: sections)
        return CoachReportItem(id: night.id, period: CoachFormat.nightTitle(night.displayName, start: night.startTime),
                               status: sections.isEmpty ? .writing : .ready, canCancel: false,
                               headline: body.headline, summary: body.summary, sections: body.sections, nights: [])
    }
}
