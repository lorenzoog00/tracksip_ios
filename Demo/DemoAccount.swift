import AuthenticationServices
import Foundation
import UserNotifications

/// The demo person's account and the server behind it: always signed in, every write
/// accepted and kept nowhere, the AI's answers written in advance (`DemoNights`). The
/// phone's own notifications are real, so the morning check-in's reminder still arrives.
final class DemoAccount: AuthService, ReportsService, CloudSyncService, CoachService, DrinkLookupService {
    /// The notification center, through the app's own service: its other calls never run here.
    private let notifications = FirebaseReportsService()
    /// The morning plans made in this run, by night.
    private var plans: [String: MorningRecord] = [:]

    // MARK: Account

    let currentUserId: String? = DemoCast.me.uid
    /// The demo's number: made up, in Mexico City's area code.
    static let phoneNumber = "+525512345678"
    let phoneNumber: String? = DemoAccount.phoneNumber
    func refreshPhoneNumber() async {}
    func onPhoneNumberChange(_ handler: @escaping () -> Void) {}
    func onSignedInChange(_ handler: @escaping (Bool) -> Void) { handler(true) }
    /// Never: the demo has no sign-out to wipe the world it seeded.
    func onSignOut(_ handler: @escaping () -> Void) {}
    func signIn(email: String, password: String) async throws {}
    func signUp(email: String, password: String, displayName: String) async throws -> Bool { true }
    func resetPassword(email: String) async throws {}
    func configureAppleRequest(_ request: ASAuthorizationAppleIDRequest) {}
    func signInWithApple(_ result: Result<ASAuthorization, Error>) async throws -> Bool { true }
    func signInWithGoogle() async throws -> Bool { true }
    func sendPhoneCode(to e164: String) async throws -> String { "demo" }
    func confirmPhoneCode(_ code: String, verificationID: String) async throws {}
    func removePhoneNumber() async throws {}
    func deleteAccount(password: String?) async -> FirebaseManager.AccountDeletionResult { .cancelled }
    func signOut() async {}

    // MARK: The account's copy

    /// Nothing comes down: the phone's seeded files are the whole account.
    func pullUserData() async -> FirebaseManager.PulledData {
        FirebaseManager.PulledData(events: [], entries: [], drinkTypes: [], challenges: [], profile: nil,
                                   coachReports: [])
    }

    /// Runs the write, so the night's ledger settles; `FirebaseManager` offline makes it a no-op.
    func attempt(_ operation: () async throws -> Void) async -> Bool {
        (try? await operation()) != nil
    }

    func pushEvent(_ event: NightEvent, logs: CloudNightLogs) async throws {}
    func pushEntry(_ entry: DrinkEntry) async throws {}
    func deleteEvent(_ id: String) async throws {}
    func deleteEntry(_ id: String) async throws {}
    func pushDrinkType(_ type: DrinkType) async throws {}
    func deleteDrinkType(_ id: String) async throws {}
    func pushChallenge(_ challenge: Challenge) async throws {}
    func deleteChallenge(_ id: String) async throws {}
    func pushProfile(_ profile: UserProfile, explicitShareStats: Bool) async throws {}
    func deleteCoachReport(reportId: String) async throws {}

    // MARK: The AI, answered in advance

    func recoveryBrief(eventId: String) async -> String? { nil }

    /// The plan for any night, after the pause the real one takes, so its "thinking" shows.
    func requestMorningPlan(eventId: String, payload: [String: Any]) async throws -> MorningCheckIn.Response {
        try await Task.sleep(for: .seconds(2))
        let picked = (payload["symptoms"] as? [String] ?? []).compactMap(Symptom.init(rawValue:))
        let record = MorningRecord(id: eventId, symptoms: picked, severity: "moderate",
                                   safety: PlanSafety(dontDrive: true, medicalHelp: false),
                                   plan: DemoNights.morningPlan, createdAt: Date())
        plans[eventId] = record
        return (record: record, pending: false, remaining: 4)
    }

    func morningPlan(eventId: String) async -> MorningRecord? { plans[eventId] }
    func morningPlans(uid: String, since: Date) async -> [MorningRecord] { [] }
    func notify(_ request: UNNotificationRequest) { notifications.notify(request) }
    func removeNotifications(_ ids: [String]) { notifications.removeNotifications(ids) }
    func notificationIds(prefix: String) async -> [String] { await notifications.notificationIds(prefix: prefix) }

    func requestCoachReport(reportId: String, data: [String: Any]) async throws {
        try await Task.sleep(for: .seconds(2))
    }

    func fetchCoachReport(reportId: String) async -> String? { DemoNights.coachText }

    func lookupDrink(query: String) async throws -> (result: DrinkLookupResult, remaining: Int?) {
        try await Task.sleep(for: .seconds(1))
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // A drink the app knows answers with its own measures; anything else as a cocktail.
        let known = DrinkType.presets.first { name.localizedCaseInsensitiveContains($0.name) }
        return (DrinkLookupResult(name: known?.name ?? (name.isEmpty ? "Carajillo" : name),
                                  volumeMl: known?.defaultVolumeMl ?? 150, abv: known?.defaultAbv ?? 12,
                                  calories: known?.caloriesPerServing ?? 150,
                                  minutes: known?.defaultDrinkingDurationMinutes ?? 15, category: "cocktail",
                                  quantity: 1), 9)
    }
}
