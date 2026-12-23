import Foundation
import Testing
import UIKit
@testable import siptrack

@MainActor
struct NightRecapTests {
    private let origin = Date(timeIntervalSince1970: 1_700_000_000)
    private let types = DrinkType.presets

    @Test func eachPhotoCarriesTheLevelTheDrinkAndTheTime() {
        let event = night("current", hour: 0, duration: 4)
        let entries = [drink("a", in: event, minute: 10), drink("b", in: event, minute: 40),
                       drink("c", in: event, minute: 70, quantity: 2)]
        let before = StoryAsset(id: "before", timestamp: event.startTime.addingTimeInterval(300), isVideo: false)
        let third = StoryAsset(id: "third", timestamp: event.startTime.addingTimeInterval(80 * 60), isVideo: false)
        let after = StoryAsset(id: "after", timestamp: event.startTime.addingTimeInterval(5 * 3600), isVideo: false)
        let night = review(event, entries: entries)
        let model = MorningRecapContent.Model(review: night, photos: [third, after, before], drinkTypes: types,
                                              offersCheckIn: false)
        // In time order; a photo outside the night is left out.
        #expect(model.photos.map(\.id) == ["before", "third"])
        #expect(model.photos[0].drinkNumber == 0)
        #expect(model.photos[0].drinkName == "No drinks yet")
        #expect(model.photos[0].bacText == "0.000")
        #expect(model.photos[1].drinkNumber == 4)
        #expect(model.photos[1].bacText == BACFormat.text(night.bac(at: third.timestamp)))
        #expect(model.heading.line.hasPrefix("2 photos · 4 drinks · 4h 0m out"))
        // It opens on the first photo: no cover repeating it.
        #expect(model.pages == [.photo(0), .photo(1), .summary])
    }

    @Test func onlyTheFirstDrinkThePeakAndTheLastPhotoAreLabelled() {
        let start = origin
        let times = [10, 25, 60, 130, 170].map { start.addingTimeInterval(Double($0) * 60) }
        let labels = MorningRecapContent.Model.labels(
            for: times, firstDrinkAt: start.addingTimeInterval(20 * 60), secondDrinkAt: start.addingTimeInterval(50 * 60),
            peakAt: start.addingTimeInterval(125 * 60), peakBAC: 0.09)
        #expect(labels == [nil, .firstDrink, nil, .peak, .lastPhoto])
        // The peak wins over the last photo; no photo near the peak, no peak label.
        let two = Array(times.suffix(2))
        #expect(MorningRecapContent.Model.labels(for: two, firstDrinkAt: nil, secondDrinkAt: nil,
                                                 peakAt: times[4], peakBAC: 0.09) == [nil, .peak])
        #expect(MorningRecapContent.Model.labels(for: [times[0]], firstDrinkAt: nil, secondDrinkAt: nil,
                                                 peakAt: times[4], peakBAC: 0.09) == [nil])
        // A night that reached Danger gets no labels.
        #expect(MorningRecapContent.Model.labels(for: times, firstDrinkAt: times[0], secondDrinkAt: nil,
                                                 peakAt: times[3], peakBAC: 0.36).allSatisfy { $0 == nil })
    }

    @Test func aNightWithoutPhotosIsItsHeadingAndItsNumbers() {
        let event = night("current", hour: 0)
        let model = MorningRecapContent.Model(review: review(event, entries: [drink("beer", in: event)]),
                                              photos: [], drinkTypes: types, offersCheckIn: true)
        #expect(model.photos.isEmpty)
        #expect(model.heading.line == "1 drink · 2h 0m out")
        #expect(model.stats.map(\.label) == ["Peak", "Drink", "Out", "Waters", "Last drink"])
        #expect(model.offersCheckIn)
        #expect(model.pages == [.summary])
    }

    @Test func theClockSplitsItsPeriodOff() {
        let (time, period) = MorningRecapContent.Model.clock(origin)
        #expect(!time.isEmpty)
        #expect(NightReview.time(origin).hasSuffix(period))
    }

    @Test func cameraPhotosAreStoredPerNightWithTheirTime() throws {
        let eventId = "photo-test-\(UUID().uuidString)"
        defer { NightPhotoStore.deleteAll(eventId: eventId) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        let taken = origin.addingTimeInterval(900)
        let saved = try #require(NightPhotoStore.save(image, eventId: eventId, takenAt: taken))
        let assets = NightPhotoStore.assets(eventId: eventId)
        #expect(assets.map(\.id) == [saved.id])
        #expect(abs(assets[0].timestamp.timeIntervalSince(taken)) < 0.01)
        #expect(NightPhotoStore.assets(eventId: eventId + "-other").isEmpty)
        NightPhotoStore.delete(id: saved.id)
        #expect(!NightPhotoStore.hasMedia(eventId: eventId))
    }

    @Test func comparisonUsesUpToFivePreviousNightsAndTheMedian() throws {
        let current = night("current", hour: 0)
        let previous = (1...6).map { night("previous-\($0)", hour: -24 * $0) }
        let future = night("future", hour: 24)
        let counts = [1, 2, 3, 4, 25, 60]
        let entries = zip(previous, counts).map { drink($0.0.id, in: $0.0, quantity: $0.1) }
            + [drink("current", in: current, quantity: 4), drink("future", in: future, quantity: 80)]
        let comparison = try #require(review(current, entries: entries, previous: previous + [future, current]).comparison)
        #expect(comparison.count == 5)
        #expect(abs(comparison.pace / comparison.usualPace - 4.0 / 3.0) < 0.000_001)
        #expect(review(current, entries: entries, previous: Array(previous.prefix(2))).comparison == nil)
    }

    @Test func concentratedStretchUsesAlcoholDoseInsteadOfDrinkCount() throws {
        let event = night("current", hour: 0, duration: 3)
        let early = drink("early", in: event, minute: 0, quantity: 2)
        var late = drink("late", in: event, minute: 80)
        late.volumeOverrideMl = 1100
        let review = review(event, entries: [early, late])
        let window = try #require(review.strongestWindow(seconds: 3600))
        #expect(window.start == late.timestamp)
        #expect(window.grams > review.alcoholGrams / 2)
    }

    @Test func thresholdTimeInterpolatesCrossingsAndStopsAtNightEnd() {
        let points = [
            BACDataPoint(date: origin.addingTimeInterval(600), bac: 0.02),
            BACDataPoint(date: origin.addingTimeInterval(1200), bac: 0.08),
            BACDataPoint(date: origin.addingTimeInterval(1800), bac: 0.02)
        ]
        let path = BACPath(timeline: points, start: origin, end: origin.addingTimeInterval(1380))
        let context = path.above(0.05)
        #expect(path.samples.first?.bac == 0)
        #expect(path.samples.last?.date == origin.addingTimeInterval(1380))
        #expect(abs(context.seconds - 480) < 0.001)
        #expect(context.firstCrossing == origin.addingTimeInterval(900))
        #expect(context.lastReturn == nil)
    }

    @Test func timePerDrinkRunsFromTheFirstDrinkToTheLast() {
        let event = night("current", hour: 0, duration: 6)
        let paced = review(event, entries: [drink("a", in: event, minute: 10), drink("b", in: event, minute: 50),
                                            drink("c", in: event, minute: 90)])
        #expect(paced.minutesPerDrink == 40)
        // Two logged at once are two drinks.
        let round = review(event, entries: [drink("a", in: event), drink("b", in: event, minute: 60, quantity: 2)])
        #expect(round.minutesPerDrink == 30)
        #expect(review(event, entries: [drink("a", in: event)]).minutesPerDrink == nil)
        #expect(review(event, entries: []).minutesPerDrink == nil)
    }

    /// A story state written before the morning recap, captions and all, still gives the
    /// photos left out of the story.
    @Test func anOldStoryStateKeepsItsExclusions() throws {
        let old = #"{"generatedAt":"2026-11-01T02:00:00Z","captions":{"photo":"Keep"},"excludedAssetIds":["other"]}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let saved = try decoder.decode(NightStoryState.self, from: Data(old.utf8))
        #expect(saved.excludedAssetIds == ["other"])
    }

    private func night(_ id: String, hour: Int, duration: Double = 2) -> NightEvent {
        let start = origin.addingTimeInterval(Double(hour) * 3600)
        return NightEvent(id: id, userId: "person", name: id, startTime: start, endTime: start.addingTimeInterval(duration * 3600),
                          drivingMode: false, bacLimit: nil, notes: nil, createdAt: start)
    }

    private func drink(_ id: String, in night: NightEvent, minute: Int = 0, quantity: Int = 1) -> DrinkEntry {
        DrinkEntry(id: id, eventId: night.id, drinkTypeId: "beer", timestamp: night.startTime.addingTimeInterval(Double(minute) * 60),
                   quantity: quantity, comment: nil, volumeOverrideMl: nil, abvOverride: nil)
    }

    private func review(_ event: NightEvent, entries: [DrinkEntry], previous: [NightEvent] = []) -> NightReview {
        NightReview(event: event, entries: entries, waters: [], foods: [], drinkTypes: types,
                    profile: UserProfile(), previousEvents: previous)
    }
}
