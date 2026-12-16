import Foundation
import Testing
import UserNotifications
@testable import siptrack

/// Where a tapped morning notification and an answered "Still out?" lead, from the app's own
/// nights and plans.
@Suite(.serialized)
@MainActor
struct RouterTests {
    private static let user = "router-tests-user"
    private static let nightId = "router-tests-night"

    private func night(_ id: String, userId: String?, start: Date, end: Date?) -> NightEvent {
        NightEvent(
            id: id, userId: userId, name: nil, startTime: start, endTime: end,
            drivingMode: false, bacLimit: nil, notes: nil, aiReport: nil, createdAt: start
        )
    }

    /// An account with only `nights` in it, whatever this simulator has stored.
    private func appState(userId: String?, nights: [NightEvent], drinksIn nightIds: [String] = []) -> AppState {
        let state = AppState()
        state.currentUserId = userId
        state.events = nights
        state.entries = nightIds.map { id in
            DrinkEntry(id: "drink-\(id)", eventId: id, drinkTypeId: DrinkType.presets[0].id,
                       timestamp: Date().addingTimeInterval(-39 * 3600), quantity: 2, comment: nil,
                       volumeOverrideMl: nil, abvOverride: nil)
        }
        state.waterEntries = []
        state.foodEntries = []
        state.morningPlans = [:]
        state.nightRecoveries = []
        return state
    }

    /// A night that ended 36 hours ago: past its morning time, and inside the 48 hours its
    /// check-in stays open.
    private func lastNight(_ id: String) -> NightEvent {
        night(id, userId: Self.user, start: Date().addingTimeInterval(-40 * 3600),
              end: Date().addingTimeInterval(-36 * 3600))
    }

    private func plan(for id: String) -> MorningRecord {
        MorningRecord(id: id, symptoms: [.headache], severity: "heavy",
                      safety: PlanSafety(dontDrive: true, medicalHelp: false), plan: .sample,
                      createdAt: Date(timeIntervalSince1970: 1_795_161_600))
    }

    // MARK: - The morning notification

    @Test func aMorningNotificationForTheCheckInNightOpensItWithTheAnswerPicked() {
        let state = appState(userId: Self.user, nights: [lastNight("friday")], drinksIn: ["friday"])
        #expect(state.morningCheckInEventId() == "friday")

        state.openMorningCheckIn(eventId: "friday", preselected: .nausea)
        #expect(state.pendingCheckIn == PendingCheckIn(eventId: "friday", preselected: .nausea))

        // A plain tap picks no tile.
        state.pendingCheckIn = nil
        state.openMorningCheckIn(eventId: "friday", preselected: nil)
        #expect(state.pendingCheckIn == PendingCheckIn(eventId: "friday", preselected: nil))
    }

    @Test func aMorningNotificationForANightWithItsPlanOpensThePlan() {
        let state = appState(userId: Self.user, nights: [lastNight("friday")], drinksIn: ["friday"])
        state.morningPlans = ["friday": plan(for: "friday")]
        // The card is no longer for it, and the quick answer is not picked again.
        #expect(state.morningCheckInEventId() == nil)

        state.openMorningCheckIn(eventId: "friday", preselected: .nausea)
        #expect(state.pendingCheckIn == PendingCheckIn(eventId: "friday", preselected: nil))
    }

    @Test func aMorningNotificationForAnyOtherNightOpensNothing() {
        let state = appState(userId: Self.user, nights: [lastNight("friday")], drinksIn: ["friday"])

        state.openMorningCheckIn(eventId: "thursday", preselected: .nausea)
        #expect(state.pendingCheckIn == nil)

        // Signed out there is no night to check in on.
        let signedOut = appState(userId: nil, nights: [lastNight("friday")], drinksIn: ["friday"])
        signedOut.openMorningCheckIn(eventId: "friday", preselected: .nausea)
        #expect(signedOut.pendingCheckIn == nil)
    }

    // MARK: - "Still out?"

    /// A night running for half an hour, on an account nobody is signed in to, so nothing
    /// is sent anywhere.
    private func stateWithRunningNight() -> AppState {
        let start = Date().addingTimeInterval(-30 * 60)
        return appState(userId: nil, nights: [night(Self.nightId, userId: nil, start: start, end: nil)])
    }

    /// What answering leaves on this simulator: the answer's time and the next question.
    private func forgetAnswers() {
        UserDefaults.standard.removeObject(forKey: "siptrack.idle-night.answered.\(Self.nightId)")
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [IdleNight.notificationId])
    }

    @Test func tappingStillOutOpensTheRunningNight() {
        let state = stateWithRunningNight()
        defer { forgetAnswers() }
        #expect(state.activeEvent?.id == Self.nightId)

        IdleNight.onAnswer?(Self.nightId, .open)
        #expect(state.pendingEventRoute == .event(Self.nightId))
        // The tap counts as an answer: the quiet clock starts again.
        #expect(IdleNight.answered(eventId: Self.nightId) != nil)
        #expect(state.activeEvent?.id == Self.nightId)
    }

    @Test func answeringStillOutKeepsTheNightAndOpensNothing() {
        let state = stateWithRunningNight()
        defer { forgetAnswers() }

        IdleNight.onAnswer?(Self.nightId, .stillOut)
        #expect(state.pendingEventRoute == nil)
        #expect(IdleNight.answered(eventId: Self.nightId) != nil)
        #expect(state.activeEvent?.id == Self.nightId)
    }

    @Test func anAnswerAboutANightThatIsNotRunningDoesNothing() {
        let state = stateWithRunningNight()
        defer { forgetAnswers() }

        let answers: [IdleNight.Answer] = [.open, .stillOut, .end]
        for answer in answers {
            IdleNight.onAnswer?("another-night", answer)
        }
        #expect(state.pendingEventRoute == nil)
        #expect(IdleNight.answered(eventId: "another-night") == nil)
        #expect(IdleNight.answered(eventId: Self.nightId) == nil)
        #expect(state.activeEvent?.id == Self.nightId)
    }
}
