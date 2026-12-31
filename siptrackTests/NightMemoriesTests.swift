import Foundation
import Testing
import UserNotifications
@testable import siptrack

/// Which nights come back in the bell and when (`NightMemories`), and what they say.
@MainActor
struct NightMemoriesTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Mexico_City") ?? .gmt
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    private func dates(_ start: Date, from: Date, to: Date) -> [(kind: NightMoment.Kind, at: Date)] {
        NightMemories.dates(nightStart: start, from: from, to: to, calendar: Self.calendar)
    }

    private func moment(_ kind: NightMoment.Kind, _ id: String, at: Date) -> NightMoment {
        NightMoment(kind: kind, eventId: id, at: at, photos: 3, drinks: 4)
    }

    @Test func aNightComesBackAMonthAHundredDaysAndEachYearLater() {
        let memories = dates(date(2026, 8, 8, 22), from: date(2026, 8, 9), to: date(2028, 12, 31))
        #expect(memories.map(\.kind) == [.month, .hundredDays, .years(1), .years(2)])
        #expect(memories.map(\.at) == [date(2026, 9, 8, 18), date(2026, 11, 16, 18), date(2027, 8, 8, 18), date(2028, 8, 8, 18)])
    }

    @Test func aNightStartedAfterMidnightBelongsToTheEveningBefore() {
        let window = (from: date(2026, 9, 1), to: date(2026, 9, 30))
        #expect(dates(date(2026, 8, 9, 2), from: window.from, to: window.to).map(\.at) == [date(2026, 9, 8, 18)])
        #expect(dates(date(2026, 8, 9, 5), from: window.from, to: window.to).map(\.at) == [date(2026, 9, 9, 18)])
    }

    @Test func onlyTheDatesAskedForComeBack() {
        let night = date(2026, 8, 8, 22)
        let evening = date(2026, 9, 8, 18)
        // Up to `to`, and after `from`: a memory falls in one of two windows that touch.
        #expect(dates(night, from: evening.addingTimeInterval(-1), to: evening).count == 1)
        #expect(dates(night, from: evening, to: evening.addingTimeInterval(3600)).isEmpty)
    }

    @Test func aWeekBringsBackItsRarestNight() {
        // Saturday and Sunday, then the Thursday that starts the next week.
        let saturday = moment(.hundredDays, "a", at: date(2027, 1, 16, 18))
        let sunday = moment(.years(1), "b", at: date(2027, 1, 17, 18))
        let wednesday = moment(.month, "c", at: date(2027, 1, 20, 18))
        let thursday = moment(.month, "d", at: date(2027, 1, 21, 18))
        let kept = NightMemories.onePerWeek([thursday, saturday, wednesday, sunday], calendar: Self.calendar)
        #expect(kept.map(\.eventId) == ["b", "d"])
        // Two alike: the later one, whatever order they come in.
        let friday = moment(.month, "e", at: date(2027, 1, 22, 18))
        #expect(NightMemories.onePerWeek([friday, thursday], calendar: Self.calendar).map(\.eventId) == ["e"])
        #expect(NightMemories.onePerWeek([thursday, friday], calendar: Self.calendar).map(\.eventId) == ["e"])
    }

    @Test func aMemorysNotificationOpensItsNightAndHasNoPicture() throws {
        let memory = moment(.years(1), "friday", at: date(2027, 8, 8, 18))
        let request = memory.notificationRequest(calendar: Self.calendar)
        #expect(request.identifier == NightMoment.notificationPrefix + memory.id)
        #expect(request.content.categoryIdentifier == NightMoment.categoryId)
        #expect(request.content.title == "On this day, a year ago")
        #expect(request.content.body == "3 photos and 4 drinks. Tap to relive it.")
        #expect(request.content.attachments.isEmpty)
        // Tapped, it opens the recap, as the morning's does.
        let open = MorningCheckIn.checkInRequest(categoryId: request.content.categoryIdentifier,
                                                 eventId: request.content.userInfo["eventId"] as? String,
                                                 actionId: UNNotificationDefaultActionIdentifier)
        #expect(open?.eventId == "friday")
        #expect(moment(.years(3), "friday", at: .now).title == "On this day, 3 years ago")
    }

    @Test func aProfileSavedBeforeMemoriesHasThemOn() throws {
        let old = Data(#"{"enabled":true,"drinksPerHour":2,"caloriesPerNight":800,"bacApproachWarning":true,"stageChangeWarning":true}"#.utf8)
        var saved = try JSONDecoder().decode(NotificationPreferences.self, from: old)
        #expect(saved.bringsMemories)
        saved.bringsMemories = false
        let again = try JSONDecoder().decode(NotificationPreferences.self, from: JSONEncoder().encode(saved))
        #expect(!again.bringsMemories)
    }
}
