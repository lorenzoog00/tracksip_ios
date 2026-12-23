//
//  ThreadStoreTests.swift
//  siptrackTests
//
//  What a photo's thread does today, pinned on a fake backend: reactions and comments go
//  to the photo they were made on and nowhere else, and a failure is rolled back with a
//  notice. Stores are built directly, never through the shared cache, so tests running at
//  once cannot reach each other's.
//

import Testing
import Foundation
@testable import siptrack

/// `ThreadService` in memory: it records every call with the photo it was for, and its
/// listeners fire when a test says so.
@MainActor
final class FakeThreadService: ThreadService {
    var uid: String? = "me"

    private(set) var summaryWatchers: [NightKey: (ListenerUpdate<ThreadSummary>) -> Void] = [:]
    private(set) var reactionWatchers: [NightKey: (ListenerUpdate<Reaction?>) -> Void] = [:]

    private(set) var reactedKeys: [NightKey] = []
    private(set) var reactedWith: [Reaction?] = []
    var reactError: Error?

    private(set) var commentKeys: [NightKey] = []
    private(set) var commentTexts: [String] = []
    var commentError: Error?

    private(set) var deletedKeys: [NightKey] = []
    private(set) var deletedIds: [String] = []
    var deleteError: Error?

    var threads: [NightKey: ThreadContents] = [:]
    var threadError: Error?
    var unavailable = false

    func currentUid() -> String? { uid }

    func watchSummary(_ key: NightKey, _ update: @escaping (ListenerUpdate<ThreadSummary>) -> Void) -> ListenerWatch {
        summaryWatchers[key] = update
        return ListenerWatch { [weak self] in self?.summaryWatchers[key] = nil }
    }

    func watchReaction(_ key: NightKey, uid: String,
                       _ update: @escaping (ListenerUpdate<Reaction?>) -> Void) -> ListenerWatch {
        reactionWatchers[key] = update
        return ListenerWatch { [weak self] in self?.reactionWatchers[key] = nil }
    }

    func react(_ key: NightKey, reaction: Reaction?) async throws -> Reaction? {
        reactedKeys.append(key)
        reactedWith.append(reaction)
        if let reactError { throw reactError }
        return reaction
    }

    func addComment(_ key: NightKey, text: String) async throws -> ThreadComment {
        commentKeys.append(key)
        commentTexts.append(text)
        if let commentError { throw commentError }
        // Like the server: no username in the answer.
        return ThreadComment(id: "sent-\(commentTexts.count)", uid: "", username: "", text: text,
                             mentions: [], at: Date())
    }

    func deleteComment(_ key: NightKey, id: String) async throws {
        deletedKeys.append(key)
        deletedIds.append(id)
        if let deleteError { throw deleteError }
    }

    func thread(_ key: NightKey) async throws -> ThreadContents {
        if let threadError { throw threadError }
        return threads[key] ?? (reactions: [], comments: [])
    }

    func isUnavailable(_ error: Error) -> Bool { unavailable }

    /// The summary doc of this photo changes.
    func deliver(_ summary: ThreadSummary, to key: NightKey) {
        summaryWatchers[key]?(.value(summary))
    }

    /// The backend ends this photo's summary listener.
    func endSummary(of key: NightKey) {
        summaryWatchers[key]?(.ended)
    }
}

@MainActor
struct ThreadStoreTests {
    /// Two photos of one night: the same owner and start, so only the photo tells them apart.
    let photoA = NightKey(owner: "ana", startedAt: 1_700_000_000_000, photoId: "photoA")
    let photoB = NightKey(owner: "ana", startedAt: 1_700_000_000_000, photoId: "photoB")
    let service = FakeThreadService()
    /// The listener back-off's clock: it only moves when a test advances it.
    let clock = ManualClock()
    private let notices = NoticeLog()

    private func store(_ key: NightKey) -> ThreadStore {
        let notices = notices
        return ThreadStore(key: key, myUid: "me", service: service, clock: clock,
                           notify: { title, _ in notices.titles.append(title) })
    }

    private func comment(_ id: String, _ text: String, uid: String = "bo") -> ThreadComment {
        ThreadComment(id: id, uid: uid, username: uid, text: text, mentions: [],
                      at: Date(timeIntervalSince1970: 1_700_000_000))
    }

    // MARK: - On the right photo

    @Test func aReactionGoesToItsOwnPhotoOnly() async {
        let a = store(photoA)
        let b = store(photoB)
        await a.react(.beer)
        #expect(service.reactedKeys == [photoA])
        #expect(service.reactedWith == [.beer])
        #expect(a.myReaction == .beer)
        #expect(b.myReaction == nil)
        #expect(b.summary.counts.isEmpty)
    }

    @Test func tappingMyReactionAgainTakesItBackOnThatPhoto() async {
        let a = store(photoA)
        await a.react(.beer)
        await a.react(.beer)
        #expect(service.reactedKeys == [photoA, photoA])
        #expect(service.reactedWith == [.beer, nil])
        #expect(a.myReaction == nil)
    }

    @Test func aCommentGoesToItsOwnPhotoOnly() async {
        let a = store(photoA)
        let b = store(photoB)
        a.myUsername = "me_name"
        let sent = await a.send("  salud  ")
        #expect(sent)
        #expect(service.commentKeys == [photoA])
        #expect(service.commentTexts == ["salud"])
        #expect(a.comments.map(\.text) == ["salud"])
        // The server leaves out who wrote it: the store fills in me.
        #expect(a.comments.first?.uid == "me")
        #expect(a.comments.first?.username == "me_name")
        #expect(a.comments.first?.isPending == false)
        #expect(b.comments.isEmpty)
    }

    @Test func aDeleteGoesToTheCommentsOwnPhoto() async {
        let a = store(photoA)
        service.threads[photoA] = (reactions: [], comments: [comment("a1", "mine", uid: "me")])
        await a.refresh()
        let deleted = await a.delete(a.comments[0])
        #expect(deleted)
        #expect(service.deletedKeys == [photoA])
        #expect(service.deletedIds == ["a1"])
        #expect(a.comments.isEmpty)
    }

    @Test func eachPhotoListensToItsOwnThread() {
        let a = store(photoA)
        let b = store(photoB)
        a.hold()
        b.hold()
        #expect(Set(service.summaryWatchers.keys) == [photoA, photoB])
        #expect(Set(service.reactionWatchers.keys) == [photoA, photoB])
    }

    @Test func aSummaryReachesOnlyItsOwnPhoto() async {
        let a = store(photoA)
        let b = store(photoB)
        a.hold()
        b.hold()
        var summary = ThreadSummary()
        summary.counts = [.beer: 2]
        summary.commentCount = 3
        summary.latest = [comment("b1", "hola")]
        service.deliver(summary, to: photoB)
        await settle(until: { b.summary.commentCount == 3 })
        #expect(b.summary == summary)
        #expect(b.shownComments.map(\.id) == ["b1"])
        #expect(a.summary == ThreadSummary())
        #expect(a.shownComments.isEmpty)
    }

    @Test func myReactionDocReachesOnlyItsOwnPhoto() async {
        let a = store(photoA)
        let b = store(photoB)
        a.hold()
        b.hold()
        service.reactionWatchers[photoA]?(.value(.water))
        await settle(until: { a.myReaction == .water })
        #expect(a.myReaction == .water)
        #expect(b.myReaction == nil)
    }

    @Test func aRefreshShowsTheThreadOfItsOwnPhoto() async {
        let a = store(photoA)
        let b = store(photoB)
        service.threads[photoA] = (reactions: [(uid: "bo", username: "bo", reaction: .beer),
                                               (uid: "me", username: "me", reaction: .water)],
                                   comments: [comment("a1", "on A")])
        service.threads[photoB] = (reactions: [], comments: [comment("b1", "on B")])
        await a.refresh()
        await b.refresh()
        #expect(a.comments.map(\.id) == ["a1"])
        #expect(b.comments.map(\.id) == ["b1"])
        // Everyone else who reacted; I am left to the view.
        #expect(a.reactedNames == ["bo"])
        #expect(b.reactedNames.isEmpty)
        #expect(a.load == .loaded)
        #expect(b.load == .loaded)
    }

    // MARK: - Failures

    @Test func aFailedReactionIsTakenBackAndSaysWhy() async {
        let a = store(photoA)
        service.reactError = URLError(.notConnectedToInternet)
        await a.react(.beer)
        #expect(a.myReaction == nil)
        #expect(a.summary.counts.isEmpty)
        #expect(notices.titles == ["Couldn't react"])
    }

    @Test func aFailedCommentIsTakenBackAndSaysWhy() async {
        let a = store(photoA)
        service.commentError = URLError(.notConnectedToInternet)
        let sent = await a.send("salud")
        #expect(!sent)
        #expect(a.comments.isEmpty)
        #expect(notices.titles == ["Couldn't send comment"])
    }

    @Test func aFailedDeletePutsTheCommentBackAndSaysWhy() async {
        let a = store(photoA)
        service.threads[photoA] = (reactions: [], comments: [comment("a1", "first", uid: "me"),
                                                             comment("a2", "second", uid: "me")])
        await a.refresh()
        service.deleteError = URLError(.notConnectedToInternet)
        let deleted = await a.delete(a.comments[0])
        #expect(!deleted)
        #expect(a.comments.map(\.id) == ["a1", "a2"])
        #expect(notices.titles == ["Couldn't delete comment"])
    }

    @Test func aGoneThreadSaysSoAndTakesNothingMore() async {
        let a = store(photoA)
        service.threadError = URLError(.fileDoesNotExist)
        service.unavailable = true
        await a.refresh()
        #expect(a.isUnavailable)
        #expect(a.load == .failed)
        await a.react(.beer)
        let sent = await a.send("hi")
        #expect(!sent)
        #expect(service.reactedKeys.isEmpty)
        #expect(service.commentKeys.isEmpty)
    }

    @Test func anEndedSummaryListenerKeepsWhatIsShown() async {
        let a = store(photoA)
        a.hold()
        var summary = ThreadSummary()
        summary.commentCount = 4
        service.deliver(summary, to: photoA)
        await settle(until: { a.summary.commentCount == 4 })
        service.endSummary(of: photoA)
        #expect(await settle(until: { service.summaryWatchers[photoA] == nil && clock.sleeping == 1 }))
        #expect(a.summary.commentCount == 4)
        // The listener is forgotten, to be tried again later.
        #expect(service.summaryWatchers[photoA] == nil)

        clock.advance(by: .seconds(2))
        #expect(await settle(until: { service.summaryWatchers[photoA] != nil }))
        #expect(a.summary.commentCount == 4)
    }

    // MARK: - Holding

    @Test func theListenersStopWhenTheLastViewLetsGo() {
        let a = store(photoA)
        a.hold()
        a.hold()
        a.release()
        #expect(service.summaryWatchers[photoA] != nil)
        a.release()
        #expect(service.summaryWatchers[photoA] == nil)
        #expect(service.reactionWatchers[photoA] == nil)
    }
}

/// The notices a store asked for, by title.
@MainActor
private final class NoticeLog {
    var titles: [String] = []
}
