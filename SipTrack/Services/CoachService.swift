import Foundation

/// The coach reports' backend: a report is asked for, then polled for while the model writes it.
@MainActor
protocol CoachService: AnyObject {
    func requestCoachReport(reportId: String, data: [String: Any]) async throws
    func fetchCoachReport(reportId: String) async -> String?
}

/// The drink form's lookup: the model fills a drink in from its name, a few times a month.
/// `remaining`: the lookups left this month, when the server says.
@MainActor
protocol DrinkLookupService: AnyObject {
    func lookupDrink(query: String) async throws -> (result: DrinkLookupResult, remaining: Int?)
}

extension FirebaseManager: CoachService, DrinkLookupService {}
