import Foundation
import Testing
import UserNotifications
@testable import siptrack

/// The morning's "your video is ready": when it fires, what it says, and what a tap opens.
@MainActor
struct NightReelTests {
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private func nov(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Self.utc.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    @Test func itFiresTwoHoursAfterTheMorningCheckIn() {
        let end = nov(21, 2)
        #expect(NightReel.fireDate(nightEnd: end, now: end, calendar: Self.utc) == nov(21, 11))
        #expect(NightReel.fireDate(nightEnd: nov(20, 23), now: nov(20, 23), calendar: Self.utc) == nov(21, 10))
        #expect(NightReel.fireDate(nightEnd: end, now: nov(21, 11), calendar: Self.utc) == nil)
        #expect(NightReel.fireDate(nightEnd: end, now: nov(24, 9), calendar: Self.utc) == nil)
    }

    @Test func itSaysNothingOfTheNightAndNamesIt() throws {
        let request = NightReel.notificationRequest(eventId: "friday", fire: nov(21, 11), calendar: Self.utc)
        #expect(request.identifier == "siptrack.reel-friday")
        #expect(!request.identifier.hasPrefix(MorningCheckIn.notificationPrefix))
        #expect(request.content.title == "Last night's video is ready")
        #expect(request.content.body == "Made from your photos. Watch it, then share it.")
        #expect(request.content.categoryIdentifier == "siptrack.reel")
        #expect(request.content.userInfo["eventId"] as? String == "friday")
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(Self.utc.date(from: trigger.dateComponents) == nov(21, 11))
        #expect(!trigger.repeats)
    }

    @Test func onlyATapOnItsOwnNotificationOpensTheVideo() {
        let tap = UNNotificationDefaultActionIdentifier
        #expect(NightReel.eventToOpen(categoryId: "siptrack.reel", eventId: "friday", actionId: tap) == "friday")
        #expect(NightReel.eventToOpen(categoryId: "siptrack.reel", eventId: "friday", actionId: UNNotificationDismissActionIdentifier) == nil)
        #expect(NightReel.eventToOpen(categoryId: MorningCheckIn.categoryId, eventId: "friday", actionId: tap) == nil)
        #expect(NightReel.eventToOpen(categoryId: "siptrack.reel", eventId: "", actionId: tap) == nil)
        #expect(NightReel.eventToOpen(categoryId: "siptrack.reel", eventId: nil, actionId: tap) == nil)
    }

    @Test func aTapOpensThatNightsVideoSignedInOrNot() {
        let router = Router()
        router.open(.reel(eventId: "friday"))
        #expect(router.pendingEventRoute == .reel("friday"))
    }
}
