import Foundation
import Testing
import UserNotifications
@testable import siptrack

/// The morning's "your video is ready": when it fires, what it says, which nights get it, and
/// what a tap opens.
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
        #expect(MorningCheckIn.notificationDate(nightEnd: end, now: end, calendar: Self.utc) == nov(21, 9))
        #expect(NightReel.fireDate(nightEnd: end, now: end, calendar: Self.utc) == nov(21, 11))
        #expect(NightReel.fireDate(nightEnd: nov(20, 23), now: nov(20, 23), calendar: Self.utc) == nov(21, 10))
        // Too late that morning, or days later: none.
        #expect(NightReel.fireDate(nightEnd: end, now: nov(21, 11), calendar: Self.utc) == nil)
        #expect(NightReel.fireDate(nightEnd: end, now: nov(24, 9), calendar: Self.utc) == nil)
    }

    @Test func itSaysTheSameWordsEveryNightAndNamesItsNight() throws {
        let request = NightReel.notificationRequest(eventId: "friday", fire: nov(21, 11), calendar: Self.utc)
        #expect(request.identifier == "siptrack.reel-friday")
        #expect(!request.identifier.hasPrefix(MorningCheckIn.notificationPrefix))
        #expect(request.content.title == "Your video from last night")
        #expect(request.content.body == "Made from your photos. Tap to watch it and share it.")
        #expect(request.content.categoryIdentifier == "siptrack.reel")
        #expect(request.content.userInfo["eventId"] as? String == "friday")
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(Self.utc.date(from: trigger.dateComponents) == nov(21, 11))
        #expect(!trigger.repeats)
        let other = NightReel.notificationRequest(eventId: "saturday", fire: nov(28, 11), calendar: Self.utc)
        #expect(other.content.title == request.content.title && other.content.body == request.content.body)
    }

    @Test func theMorningNotificationIsUnchangedByTheSharedBuilder() throws {
        let request = MorningCheckIn.notificationRequest(eventId: "friday", nightEnd: nov(21, 2), calendar: Self.utc)
        #expect(request.identifier == MorningCheckIn.notificationId(eventId: "friday"))
        #expect(request.content.categoryIdentifier == MorningCheckIn.categoryId)
        #expect(request.content.title == MorningCheckIn.notificationTitle)
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(Self.utc.date(from: trigger.dateComponents) == nov(21, 9))
    }

    @Test func onlyATapOnItsOwnNotificationOpensTheVideo() {
        let tap = UNNotificationDefaultActionIdentifier
        #expect(NightReel.eventToOpen(categoryId: "siptrack.reel", eventId: "friday", actionId: tap) == "friday")
        #expect(NightReel.eventToOpen(categoryId: "siptrack.reel", eventId: "friday",
                                      actionId: UNNotificationDismissActionIdentifier) == nil)
        #expect(NightReel.eventToOpen(categoryId: "siptrack.reel", eventId: "friday", actionId: "morning.fine") == nil)
        #expect(NightReel.eventToOpen(categoryId: MorningCheckIn.categoryId, eventId: "friday", actionId: tap) == nil)
        #expect(NightReel.eventToOpen(categoryId: "siptrack.reel", eventId: "", actionId: tap) == nil)
        #expect(NightReel.eventToOpen(categoryId: "siptrack.reel", eventId: nil, actionId: tap) == nil)
        // The check-in leaves the video's notification alone.
        #expect(MorningCheckIn.checkInRequest(categoryId: "siptrack.reel", eventId: "friday", actionId: tap) == nil)
    }

    @Test func aTapOpensThatNightsVideoOnNights() {
        #expect(DeepLinkPlan.steps(for: .reel(eventId: "friday"), in: DeepLinkContext()) == [.onNights(.reel("friday"))])
        #expect(RouteHost.opensOnNights(.reel("friday")))
        let router = Router()
        router.open(.reel(eventId: "friday"))
        #expect(router.pendingEventRoute == .reel("friday"))
    }

    @Test func onlyANightWithAPhotoInItsStoryMakesAVideo() {
        let story = ReelFixtures.story(photos: 3)
        let assets = story.moments.compactMap(\.asset)
        let folder = TestApp.folder()
        #expect(NightStoryStore(storage: DataStore(directory: folder), photos: { _ in assets }).makesVideo(story.review))
        #expect(!NightStoryStore(storage: DataStore(directory: folder), photos: { _ in [] }).makesVideo(story.review))
        // Photos taken outside the night, or all left out of its story, make none.
        let outside = assets.map { StoryAsset(id: $0.id, timestamp: $0.timestamp.addingTimeInterval(-86_400), isVideo: false) }
        #expect(!NightStoryStore(storage: DataStore(directory: folder), photos: { _ in outside }).makesVideo(story.review))
        let stories = NightStoryStore(storage: DataStore(directory: folder), photos: { _ in assets })
        var allLeftOut = NightStoryState()
        allLeftOut.excludedAssetIds = Set(assets.map(\.id))
        stories.save(allLeftOut, of: story.review.event.id)
        #expect(!stories.makesVideo(story.review))
    }

    @Test func endingANightThatMakesAVideoSetsItsNotificationAndTheNextNightKeepsIt() async {
        let app = TestApp()
        app.state.reports.makesVideo = { _ in true }
        let night = app.state.nightOps.createEvent(name: "Friday", drivingMode: false, bacLimit: nil)
        app.state.nightOps.endEvent(night.id)
        let reel = NightReel.notificationId(eventId: night.id)
        #expect(app.reports.notified.map(\.identifier) == [reel])

        let morning = MorningCheckIn.notificationId(eventId: night.id)
        app.reports.queuedIds = [morning, reel]
        app.state.nightOps.createEvent(name: "Saturday", drivingMode: false, bacLimit: nil)
        for _ in 0..<100 where app.reports.removed.isEmpty { await Task.yield() }
        // Both nights' starts clear the queued check-in; neither touches the video's.
        #expect(Set(app.reports.removed) == [morning])
    }

    @Test func endingANightThatMakesNoVideoSetsNone() {
        let app = TestApp()
        let night = app.state.nightOps.createEvent(name: "Friday", drivingMode: false, bacLimit: nil)
        app.state.nightOps.endEvent(night.id)
        #expect(app.reports.notified.isEmpty)
    }
}
