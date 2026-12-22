import Foundation
import Testing
import UserNotifications
@testable import siptrack

struct IdleNightTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func after(_ hours: Double) -> Date {
        start.addingTimeInterval(hours * 3600)
    }

    @Test func withNothingLoggedTheNightIsQuietFromItsStart() {
        #expect(IdleNight.lastActivity(started: start, logs: [], answered: nil) == start)
    }

    @Test func theLatestLogOrAnswerCounts() {
        #expect(IdleNight.lastActivity(started: start, logs: [after(2), after(1)], answered: nil) == after(2))
        #expect(IdleNight.lastActivity(started: start, logs: [after(1)], answered: after(3)) == after(3))
    }

    @Test func asksAfterTwoQuietHours() {
        // Typed first: inside #expect a literal sum can be read as an Int, which never
        // equals the Double? it is compared with.
        let twoHours: TimeInterval = 7200
        let halfHour: TimeInterval = 1800
        #expect(IdleNight.askDelay(lastActivity: start, now: start) == twoHours)
        #expect(IdleNight.askDelay(lastActivity: start, now: after(1.5)) == halfHour)
        #expect(IdleNight.askDelay(lastActivity: start, now: after(2)) == nil)
    }

    @Test func endsFiveHoursAfterAskingWithNoAnswer() {
        #expect(!IdleNight.isOver(lastActivity: start, now: after(6.9)))
        #expect(IdleNight.isOver(lastActivity: start, now: after(7)))
    }

    @Test func theNightEndsAnHourAfterTheLastActivityNotWhenItIsClosed() {
        #expect(IdleNight.endTime(lastActivity: after(3)) == after(4))
    }

    @Test func theQuestionCarriesBothAnswersAndTheNight() {
        let request = IdleNight.notificationRequest(eventId: "night", delay: 60)
        #expect(request.content.categoryIdentifier == IdleNight.categoryId)
        #expect(request.content.userInfo["eventId"] as? String == "night")
        #expect(IdleNight.category().actions.map(\.identifier) == [IdleNight.stillOutAction, IdleNight.endAction])
    }

    @Test func onlyItsOwnNotificationIsAnswered() {
        #expect(IdleNight.answer(categoryId: IdleNight.categoryId, actionId: IdleNight.endAction) == .end)
        #expect(IdleNight.answer(categoryId: IdleNight.categoryId, actionId: IdleNight.stillOutAction) == .stillOut)
        #expect(IdleNight.answer(categoryId: IdleNight.categoryId,
                                 actionId: UNNotificationDefaultActionIdentifier) == .open)
        #expect(IdleNight.answer(categoryId: IdleNight.categoryId,
                                 actionId: UNNotificationDismissActionIdentifier) == nil)
        #expect(IdleNight.answer(categoryId: "other", actionId: IdleNight.endAction) == nil)
    }

    // MARK: - Ended by the server

    @Test func theServerMarksOnlyTheNightsItEndedForBeingIdle() {
        let ids = FirebaseManager.idleEndedIds([
            (id: "quiet", data: ["started_at": 1.0, "ended_at": 2.0, "ended_by": "idle"]),
            (id: "ended-by-hand", data: ["started_at": 1.0, "ended_at": 2.0]),
            (id: "running", data: ["started_at": 1.0, "active_at": 1.5]),
            (id: "odd", data: ["ended_by": 7])
        ])
        #expect(ids == ["quiet"])
    }

    @Test func aServerIdleEndReadsLikeThisPhonesOwn() {
        #expect(LiveNightController.cloudEndHow(endedIdle: true) == .quiet)
        #expect(LiveNightController.cloudEndHow(endedIdle: false) == .elsewhere)
    }
}
