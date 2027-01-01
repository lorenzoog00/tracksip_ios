import Foundation
import Testing
@testable import siptrack

@MainActor
struct NightOverTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - The graph

    @Test func theNightStartsSoberAndEndsWithEverythingLogged() {
        let summary = night(drinksAt: [30, 60, 90])
        let first = summary.moment(at: 0)
        #expect(first.drinks == 0)
        #expect(first.bac == 0)
        let last = summary.moment(at: 1)
        #expect(last.drinks == 3)
        #expect(last.time == summary.end)
        #expect(last.peak == summary.peak)
        #expect(last.peak > 0)
    }

    @Test func draggingShowsTheNightAsItStoodThen() {
        // 4 hours, so a quarter of the way is minute 60.
        let summary = night(drinksAt: [30, 60, 90])
        let quarter = summary.moment(at: 0.25)
        #expect(quarter.time == start.addingTimeInterval(3600))
        #expect(quarter.drinks == 2)
        #expect(quarter.bac > 0)
        #expect(quarter.peak <= summary.peak)
    }

    @Test func draggingPastEitherEndStaysInTheNight() {
        let summary = night(drinksAt: [30])
        #expect(summary.moment(at: -2).time == summary.start)
        #expect(summary.moment(at: 3).time == summary.end)
    }

    @Test func aNightWithNothingLoggedHasNoCurveToDrag() {
        let summary = night(drinksAt: [])
        #expect(!summary.hasCurve)
        #expect(summary.moment(at: 0.5).bac == 0)
        #expect(summary.moment(at: 1).drinks == 0)
    }

    @Test func aDrinkInTheLastSecondsStillCounts() {
        let summary = night(drinksAt: [240])
        #expect(summary.moment(at: 1).drinks == 1)
        #expect(summary.fraction(of: summary.end) == 1)
    }

    // MARK: - What it says

    @Test func onlyANightThatEndedItselfSaysWhy() {
        let soon = start.addingTimeInterval(10 * 3600)
        #expect(night(drinksAt: [30], how: .you, now: soon).reason == nil)
        let quiet = night(drinksAt: [30], how: .quiet, now: soon).reason
        #expect(quiet?.contains("7 hours") == true)
        #expect(quiet?.contains("we ended it at") == true)
    }

    @Test func anOldEndingNamesItsDay() {
        let end = start
        #expect(NightOverSummary.when(end, now: end.addingTimeInterval(3600)).hasPrefix("at "))
        #expect(NightOverSummary.when(end, now: end.addingTimeInterval(2 * 86_400)).hasPrefix("on "))
    }

    @Test func anEmptiedGlassNeverReadsAsSober() {
        let end = start.addingTimeInterval(4 * 3600)
        let drunk = night(drinksAt: [30, 60, 200], bacNow: 0.094, now: end)
        #expect(drunk.stillDrunk?.contains("0.094") == true)
        #expect(drunk.stillDrunk?.contains("sober around") == true)
        #expect(night(drinksAt: [30], bacNow: 0, now: end).stillDrunk == nil)
    }

    @Test func theGlassHoldsThePeakWhenNobodyWasWatching() {
        let quiet = night(drinksAt: [30, 60], how: .quiet, bacNow: 0)
        #expect(quiet.glassBAC == quiet.peak)
        #expect(night(drinksAt: [30, 60], how: .you, bacNow: 0.02).glassBAC == 0.02)
    }

    // MARK: - The animation

    @Test func everythingIsInPlaceWhenItFinishes() {
        let end = NightOverTiming.length
        #expect(NightOverTiming.glass(end) == 0)
        #expect(NightOverTiming.sky(end) == 1)
        #expect(NightOverTiming.sweep(end) == 1)
        #expect(NightOverTiming.title(end) == 1)
        #expect(NightOverTiming.buttons(end) == 1)
    }

    @Test func itStartsOnTheNightScreensGlass() {
        #expect(NightOverTiming.glassMove(0) == 0)
        #expect(NightOverTiming.drain(0) == 0)
        #expect(NightOverTiming.glass(0) == 1)
        #expect(NightOverTiming.number(0) == 1)
        #expect(NightOverTiming.sky(0) == 0)
    }

    // MARK: - How it feels

    @Test func onlyANightThePersonEndedBuzzes() {
        #expect(NightEnding.How.you.haptic == .success)
        #expect(NightEnding.How.quiet.haptic == nil)
        #expect(NightEnding.How.elsewhere.haptic == nil)
    }

    // MARK: - The lock screen's "added"

    @Test func aSecondLockScreenTapKeepsItsMessageWhenTheFirstIsDone() {
        var message = LockScreenMessage()
        message.show("Beer added")
        message.show("Water added")
        message.done()
        #expect(message.text == "Water added")
        message.done()
        #expect(message.text == nil)
        // One done with nothing up doesn't cut the next one short.
        message.done()
        message.show("Beer added")
        #expect(message.text == "Beer added")
    }

    // MARK: - Telling the push server

    @Test func tapsMadeWhileTheServerIsSlowSendOnlyTheNewestState() async throws {
        let queue = LatestCallQueue()
        var sent: [Int] = []
        var answer: CheckedContinuation<Void, Never>?
        queue.send {
            sent.append(1)
            await withCheckedContinuation { answer = $0 }
            return true
        }
        for _ in 0..<100 where answer == nil { await Task.yield() }
        let slow = try #require(answer)
        for tap in 2...4 { queue.send { sent.append(tap); return true } }
        slow.resume()
        await queue.finish()
        #expect(sent == [1, 4])
    }

    @Test func aFailedCallIsMadeOnceMoreAndATakenOneIsNot() async {
        let queue = LatestCallQueue()
        var sent: [Int] = []
        queue.send { sent.append(1); return sent.count > 1 }
        await queue.finish()
        #expect(sent == [1, 1])
        queue.send { sent.append(2); return true }
        await queue.finish()
        await queue.finish()
        #expect(sent == [1, 1, 2])
    }

    @Test func anOlderStateThatFailedIsNotSentOverANewerOne() async throws {
        let queue = LatestCallQueue()
        var sent: [Int] = []
        var answer: CheckedContinuation<Void, Never>?
        queue.send {
            sent.append(1)
            await withCheckedContinuation { answer = $0 }
            return false
        }
        for _ in 0..<100 where answer == nil { await Task.yield() }
        let failing = try #require(answer)
        queue.send { sent.append(2); return true }
        failing.resume()
        await queue.finish()
        await queue.finish()
        #expect(sent == [1, 2])
    }

    // MARK: - Kept until seen

    @Test func anEndingIsKeptUntilItsScreenPlays() throws {
        let name = "NightOverTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(NightEnding.unseen(in: defaults) == nil)
        let ending = NightEnding(eventId: "night", how: .quiet)
        NightEnding.saveUnseen(ending, in: defaults)
        #expect(NightEnding.unseen(in: defaults) == ending)
        NightEnding.saveUnseen(nil, in: defaults)
        #expect(NightEnding.unseen(in: defaults) == nil)
    }

    /// A 4-hour night with a beer at each of `drinksAt`, in minutes from its start.
    private func night(drinksAt minutes: [Int], how: NightEnding.How = .you, bacNow: Double = 0,
                         now: Date? = nil) -> NightOverSummary {
        let event = NightEvent(id: "night", userId: "person", name: nil, startTime: start,
                               endTime: start.addingTimeInterval(4 * 3600),
                               drivingMode: false, bacLimit: nil, notes: nil, createdAt: start)
        let entries = minutes.map { minute in
            DrinkEntry(id: "drink-\(minute)", eventId: event.id, drinkTypeId: "beer",
                       timestamp: start.addingTimeInterval(Double(minute) * 60),
                       quantity: 1, comment: nil, volumeOverrideMl: nil, abvOverride: nil)
        }
        let review = NightReview(event: event, entries: entries, waters: [], foods: [],
                                 drinkTypes: DrinkType.presets, profile: UserProfile(), previousEvents: [])
        return NightOverSummary(how: how, review: review, bacNow: bacNow,
                                now: now ?? start.addingTimeInterval(4 * 3600))
    }
}
