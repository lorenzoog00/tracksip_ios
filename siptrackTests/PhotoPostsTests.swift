//
//  PhotoPostsTests.swift
//  siptrackTests
//

import Testing
import Foundation
import UIKit
import Combine
@testable import siptrack

@MainActor
struct PhotoPostsTests {
    // MARK: - Thread keys

    @Test func nightKeyIdWithoutPhoto() {
        #expect(NightKey(owner: "u", startedAt: 123).id == "u_123")
    }

    @Test func nightKeyIdWithPhoto() {
        #expect(NightKey(owner: "u", startedAt: 123, photoId: "abc").id == "u_123_abc")
    }

    @Test func aPhotoThreadIsCalledAPhoto() {
        #expect(NightThreadCopy.title(isOwn: false, ownerName: "beto") == "@beto's photo")
        #expect(NightThreadCopy.title(isOwn: true, ownerName: "me") == "Your photo")
        #expect(NightThreadCopy.title(isOwn: false, ownerName: "") == "Comments")
    }

    @Test func photoKeysAreDistinctFromTheNightKey() {
        let night = NightKey(owner: "u", startedAt: 123)
        let photo = NightKey(owner: "u", startedAt: 123, photoId: "abc")
        #expect(night != photo)
        #expect(Set([night, photo]).count == 2)
    }

    // MARK: - Push routes

    private func thread(photoId: Any?) -> PushRoute {
        var info: [AnyHashable: Any] = ["route": "thread", "owner": "u", "started_at": 123]
        if let photoId { info["photo_id"] = photoId }
        return PushRoute(userInfo: info)
    }

    @Test func pushRouteParsesPhotoId() {
        #expect(thread(photoId: "abc") == .thread(owner: "u", startedAt: 123, photoId: "abc"))
    }

    /// A reaction or comment on the night itself, from an older version of the app: a night
    /// takes neither here, so there is no sheet to open.
    @Test func aPushAboutTheNightItselfOpensSocial() {
        #expect(thread(photoId: nil) == .social)
    }

    @Test func pushRouteRejectsBadPhotoId() {
        for bad in ["a/b", "a_b", "", "a b", 7] as [Any] {
            #expect(thread(photoId: bad) == .social)
        }
    }

    @Test func photosPushFeatureIsRegistered() {
        #expect(FirebaseManager.pushFeatures.contains("photos"))
    }

    // MARK: - Posts

    private let postStart: Int64 = 1_799_990_000_000
    private let takenAt = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func parsesFirestorePost() {
        // Firestore hands integers back as Int64.
        let doc: [String: Any] = [
            "taken_at": Int64(1_800_000_123_000),
            "main_url": "https://storage.example.com/main.jpg",
            "inset_url": "https://storage.example.com/inset.jpg",
            "drink_name": "IPA",
            "drink_icon": "beer-outline",
            "drink_number": Int64(3),
            "bac": 0.052
        ]
        #expect(PhotoPost.parse(doc, id: "p1", owner: "u1", startedAt: postStart) == PhotoPost(
            id: "p1",
            owner: "u1",
            startedAt: postStart,
            takenAt: Date(timeIntervalSince1970: 1_800_000_123),
            mainURL: URL(string: "https://storage.example.com/main.jpg")!,
            insetURL: URL(string: "https://storage.example.com/inset.jpg")!,
            drinkName: "IPA",
            drinkIcon: "beer-outline",
            drinkNumber: 3,
            bac: 0.052
        ))
    }

    @Test func parsesCallableDTO() throws {
        // JSONSerialization hands back NSNumber, and NSNull for what the server left empty.
        let dto: [String: Any] = [
            "id": "p2",
            "started_at": NSNumber(value: postStart),
            "taken_at": NSNumber(value: Int64(1_800_000_123_000)),
            "main_url": "https://storage.example.com/main.jpg",
            "inset_url": NSNull(),
            "drink_name": NSNull(),
            "drink_icon": NSNull(),
            "drink_number": NSNumber(value: 0),
            "bac": NSNull()
        ]
        let post = try #require(PhotoPost.parse(dto, id: "p2", owner: "me", startedAt: postStart))
        #expect(post.id == "p2")
        #expect(post.owner == "me")
        #expect(post.startedAt == postStart)
        #expect(post.takenAt == Date(timeIntervalSince1970: 1_800_000_123))
        #expect(post.mainURL == URL(string: "https://storage.example.com/main.jpg"))
        #expect(post.insetURL == nil)
        #expect(post.drinkName == nil)
        #expect(post.drinkIcon == nil)
        #expect(post.drinkNumber == 0)
        #expect(post.bac == nil)
    }

    @Test func rejectsPostWithoutMainURL() {
        let base: [String: Any] = ["taken_at": Int64(1_800_000_123_000), "drink_number": 1]
        #expect(PhotoPost.parse(base, id: "p", owner: "u", startedAt: postStart) == nil)
        for bad in [NSNull(), "", "not a url", "http://storage.example.com/main.jpg", 42] as [Any] {
            var doc = base
            doc["main_url"] = bad
            #expect(PhotoPost.parse(doc, id: "p", owner: "u", startedAt: postStart) == nil)
        }
        // A photo without a time is no post either.
        #expect(PhotoPost.parse(["main_url": "https://storage.example.com/m.jpg"],
                                id: "p", owner: "u", startedAt: postStart) == nil)
        // A bad inset only drops the inset.
        var good = base
        good["main_url"] = "https://storage.example.com/m.jpg"
        good["inset_url"] = "javascript:alert(1)"
        let post = PhotoPost.parse(good, id: "p", owner: "u", startedAt: postStart)
        #expect(post != nil)
        #expect(post?.insetURL == nil)
    }

    @Test func payloadLeavesOutWhatIsMissing() {
        let bare = PostPayload(
            photoId: "AbCdEfGhIjKlMnOpQrSt", startedAt: postStart, takenAt: Date(timeIntervalSince1970: 1_800_000_123),
            mainJpeg: Data([1, 2, 3]), insetJpeg: nil, drinkName: nil, drinkIcon: nil, drinkNumber: 0, bac: nil
        ).callableData
        #expect(Set(bare.keys) == ["photoId", "startedAt", "takenAt", "mainJpegBase64", "drinkNumber"])
        #expect(bare["photoId"] as? String == "AbCdEfGhIjKlMnOpQrSt")
        #expect(bare["startedAt"] as? Int64 == postStart)
        #expect(bare["takenAt"] as? Int64 == 1_800_000_123_000)
        #expect(bare["mainJpegBase64"] as? String == "AQID")

        let full = PostPayload(
            photoId: "AbCdEfGhIjKlMnOpQrSt", startedAt: postStart, takenAt: Date(timeIntervalSince1970: 1_800_000_123),
            mainJpeg: Data([1, 2, 3]), insetJpeg: Data([4]), drinkName: "IPA", drinkIcon: "beer-outline",
            drinkNumber: 2, bac: 0.041
        ).callableData
        #expect(full["insetJpegBase64"] as? String == "BA==")
        #expect(full["drinkName"] as? String == "IPA")
        #expect(full["drinkIcon"] as? String == "beer-outline")
        #expect(full["drinkNumber"] as? Int == 2)
        #expect(full["bac"] as? Double == 0.041)
    }

    @Test func stampFieldsAreClampedToServerLimits() {
        let longName = String(repeating: "a", count: 61)
        let clamped = PhotoStamp(drinkName: longName, drinkIcon: String(repeating: "b", count: 41),
                                 drinkNumber: 1200, bac: 0.75).clampedToServerLimits()
        // A BAC above 0.6 is a logging mistake: the stamp goes without it.
        #expect(clamped.bac == nil)
        #expect(clamped.drinkName == String(repeating: "a", count: 60))
        #expect(clamped.drinkIcon == String(repeating: "b", count: 40))
        #expect(clamped.drinkNumber == 999)

        // Inside the limits, nothing changes; 0.6 itself is kept.
        let fine = PhotoStamp(drinkName: "IPA", drinkIcon: "beer-outline", drinkNumber: 3, bac: 0.6)
        #expect(fine.clampedToServerLimits() == fine)
        #expect(PhotoStamp(drinkName: nil, drinkIcon: nil, drinkNumber: 0, bac: 0).clampedToServerLimits().bac == 0)

        // Cut on whole characters, by UTF-16 units: a flag is one character of four units.
        let flagLast = String(repeating: "a", count: 59) + "🇲🇽"
        let cut = PhotoStamp(drinkName: flagLast, drinkIcon: nil, drinkNumber: 1, bac: nil).clampedToServerLimits()
        #expect(cut.drinkName == String(repeating: "a", count: 59))
        let flags = PhotoStamp(drinkName: String(repeating: "🇲🇽", count: 20), drinkIcon: nil, drinkNumber: 1, bac: nil)
            .clampedToServerLimits()
        #expect(flags.drinkName == String(repeating: "🇲🇽", count: 15))
        #expect((flags.drinkName?.utf16.count ?? 0) <= 60)

        // The callable is sent the clamped stamp, even for a post queued before the clamp.
        let data = PostPayload(
            photoId: "AbCdEfGhIjKlMnOpQrSt", startedAt: postStart, takenAt: Date(timeIntervalSince1970: 1_800_000_123),
            mainJpeg: Data([1]), insetJpeg: nil, drinkName: longName, drinkIcon: nil, drinkNumber: 1200, bac: 0.75
        ).callableData
        #expect(data["bac"] == nil)
        #expect((data["drinkName"] as? String)?.utf16.count == 60)
        #expect(data["drinkNumber"] as? Int == 999)
    }

    @Test func stampPartsMakeUpTheStampText() {
        let stamps = [
            PhotoStamp(drinkName: "Margarita", drinkIcon: "cocktail", drinkNumber: 3, bac: 0.061),
            PhotoStamp(drinkName: nil, drinkIcon: nil, drinkNumber: 2, bac: nil),
            PhotoStamp(drinkName: "IPA", drinkIcon: nil, drinkNumber: 0, bac: 0.01)
        ]
        for stamp in stamps {
            let parts = stamp.parts
            #expect(parts.name + parts.count + (parts.bac.map { " · " + $0 } ?? "") == stamp.text)
        }
        #expect(stamps[0].parts.name == "Margarita")
        #expect(stamps[0].parts.count == " · drink 3")
        #expect(stamps[0].parts.bac == "0.061%")
        #expect(stamps[2].parts.bac == nil)
    }

    @Test func aQueuedPostKeepsTheClampedStamp() async throws {
        let harness = PostHarness()
        try #require(harness.post(stamp: PhotoStamp(drinkName: String(repeating: "x", count: 70), drinkIcon: "beer-outline",
                                                   drinkNumber: 1500, bac: 0.9)) != nil)
        // Queued clamped, so "Posting…" shows the stamp friends will see.
        let entry = try #require(harness.center.pending.first)
        #expect(entry.drinkName?.utf16.count == 60)
        #expect(entry.drinkNumber == 999)
        #expect(entry.bac == nil)
        await harness.center.waitUntilIdle()
        let sent = try #require(harness.uploader.posted.first)
        #expect(sent.drinkNumber == 999)
        #expect(sent.bac == nil)
    }

    @Test func photoIdsAreTwentyLettersAndDigits() {
        let ids = (0..<50).map { _ in PhotoPostId.make() }
        #expect(ids.allSatisfy { PhotoPostId.isValid($0) })
        #expect(Set(ids).count == ids.count)
        #expect(!PhotoPostId.isValid("AbCdEfGhIjKlMnOpQrS"))
        #expect(!PhotoPostId.isValid("AbCdEfGhIjKlMnOpQr_t"))
    }

    @Test func uploadJPEGsAreSizedForTheirSlot() throws {
        let photo = PostHarness.image(width: 3000, height: 2000)
        let main = try #require(PostJPEG.mainJPEG(photo))
        let inset = try #require(PostJPEG.insetJPEG(photo))
        #expect(main.count <= 1_500_000)
        #expect(inset.count <= 512 * 1024)
        let mainImage = try #require(UIImage(data: main))
        let insetImage = try #require(UIImage(data: inset))
        #expect(mainImage.size == CGSize(width: 1440, height: 960))
        #expect(insetImage.size == CGSize(width: 1080, height: 720))
        // Never scaled up.
        let small = try #require(PostJPEG.mainJPEG(PostHarness.image(width: 400, height: 300)))
        #expect(UIImage(data: small)?.size == CGSize(width: 400, height: 300))
    }

    // MARK: - A post found on the server

    @Test func aPostWhoseAnswerNeverComesIsFoundOnTheServer() async throws {
        let harness = PostHarness()
        harness.storedCheck = StoredPostCheck(after: .milliseconds(20), every: .milliseconds(20))
        harness.relaunch()
        var notices: [PostedNotice] = []
        let watch = harness.center.didPost.sink { notices.append($0) }
        defer { watch.cancel() }
        harness.uploader.holdPosts = true
        let asset = try #require(harness.post())
        await harness.waitForPostCalls(1)
        let sent = try #require(harness.uploader.posted.first)
        // Stored, but its answer never comes back.
        harness.uploader.keepsPosts = true
        // The checks run on the main actor, which every test shares: up to 10 s on a busy
        // runner, done as soon as the post is found.
        for _ in 0..<500 {
            if harness.center.pending.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        // Posted now: its card, the preview and the toast need nothing more.
        #expect(harness.center.pending.isEmpty)
        #expect(harness.center.confirmed.map(\.id) == [sent.photoId])
        #expect(notices == [PostedNotice(photoId: sent.photoId, localAssetId: asset.id)])
        let found = try #require(harness.center.confirmed.first)
        #expect(harness.center.photoCache.image(for: found.mainURL) != nil)

        // The answer turning up late changes nothing.
        harness.uploader.releasePosts()
        await harness.center.waitUntilIdle()
        #expect(notices.count == 1)
        #expect(harness.uploader.posted.count == 1)
    }

    @Test func aCallThatFailsAfterStoringIsNotSentAgain() async throws {
        let harness = PostHarness()
        var notices: [PostedNotice] = []
        let watch = harness.center.didPost.sink { notices.append($0) }
        defer { watch.cancel() }
        // A dropped connection on the way back (no status, so a hiccup), though the server
        // has it all the same.
        harness.uploader.postError = NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)
        harness.uploader.keepsPosts = true
        let payloadPhoto = try #require(harness.post())
        await harness.center.waitUntilIdle()
        let sent = try #require(harness.uploader.posted.first)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.center.confirmed.map(\.id) == [sent.photoId])
        #expect(notices.map(\.localAssetId) == [payloadPhoto.id])
        #expect(harness.uploader.posted.count == 1)
    }

    // MARK: - Monitoring

    @Test func eachAttemptReportsItsStartAndItsOutcome() async throws {
        let harness = PostHarness()
        harness.uploader.postError = callableError("UNAVAILABLE")
        try #require(harness.post() != nil)
        await harness.center.waitUntilIdle()
        harness.uploader.postError = nil
        harness.now = harness.now.addingTimeInterval(20)
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.monitor.events == [
            .photoUploadStarted, .photoUploadFailed(step: "call", code: "UNAVAILABLE"),
            .photoUploadStarted, .photoUploadOK,
        ])
        // A retry on its way is not given up on: nothing for Crashlytics.
        #expect(harness.monitor.errors.isEmpty)
    }

    @Test func aPostFoundStoredAfterAFailedCallIsReportedAsPosted() async throws {
        let harness = PostHarness()
        harness.uploader.postError = NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)
        harness.uploader.keepsPosts = true
        try #require(harness.post() != nil)
        await harness.center.waitUntilIdle()
        #expect(harness.monitor.events == [.photoUploadStarted, .photoUploadOK])
    }

    /// A post the queue gives up on is a non-fatal in Crashlytics, as its domain and code.
    @Test func aRejectedPostGoesToCrashlytics() async throws {
        let harness = PostHarness()
        harness.uploader.postError = callableError("INVALID_ARGUMENT", message: "what someone typed")
        try #require(harness.post() != nil)
        await harness.center.waitUntilIdle()
        #expect(harness.monitor.errors == [
            RecordingMonitoring.RecordedError(domain: "FirebaseManager", code: 400, place: "photo.upload"),
        ])
    }

    /// An account without a username was never meant to post: not a failure.
    @Test func aPostWithoutAUsernameIsNoFailure() async throws {
        let harness = PostHarness()
        harness.uploader.postError = callableError("PERMISSION_DENIED", message: "Pick a username first.")
        try #require(harness.post() != nil)
        await harness.center.waitUntilIdle()
        #expect(harness.monitor.errors.isEmpty)
        #expect(!harness.monitor.events.contains { $0.name == "photo_upload_failed" })
    }

    @Test func eachStepOfAPostLeavesABreadcrumb() async throws {
        let harness = PostHarness()
        try #require(harness.post() != nil)
        await harness.center.waitUntilIdle()
        let steps = harness.monitor.steps.map { $0.split(separator: " ").first.map(String.init) ?? "" }
        #expect(steps.starts(with: ["enqueue", "upload", "answer", "posted"]))
    }

    @Test func aPostNotOnTheServerKeepsWaiting() async throws {
        let harness = PostHarness()
        harness.uploader.postError = NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)
        try #require(harness.post() != nil)
        await harness.center.waitUntilIdle()
        // Looked for, not there: it waits for its retry as before.
        #expect(harness.uploader.storedLookups >= 1)
        #expect(harness.center.pending.first?.state == .waiting)
        #expect(harness.center.confirmed.isEmpty)
    }

    // MARK: - The preview's Post button

    @Test func thePreviewsButtonFollowsItsShotUntilTheServerConfirmsIt() async throws {
        let harness = PostHarness()
        harness.uploader.holdPosts = true
        let progress = PostProgress(center: harness.center)
        #expect(progress.phase == .ready)
        progress.start(posts: true)
        let asset = try #require(harness.post())
        progress.finished(.queued(asset))
        // Going up: "Posting…".
        #expect(progress.phase == .posting)
        await harness.waitForPostCalls(1)
        harness.uploader.releasePosts()
        await harness.center.waitUntilIdle()
        #expect(progress.phase == .posted)
    }

    @Test func aQuickAnswerIsNeverMissed() async throws {
        let harness = PostHarness()
        let progress = PostProgress(center: harness.center)
        progress.start(posts: true)
        let asset = try #require(harness.post())
        // Confirmed before the button hears which photo is its own.
        await harness.center.waitUntilIdle()
        progress.finished(.queued(asset))
        #expect(progress.phase == .posted)
    }

    @Test func aPostTheServerTurnsDownSaysWhyOnThePreview() async throws {
        let harness = PostHarness()
        harness.uploader.postError = callableError("INVALID_ARGUMENT", message: "That photo can't be posted.")
        let progress = PostProgress(center: harness.center)
        progress.start(posts: true)
        let asset = try #require(harness.post())
        progress.finished(.queued(asset))
        await harness.center.waitUntilIdle()
        guard case .rejected(let reason) = progress.phase else {
            Issue.record("Expected the rejection, got \(progress.phase)")
            return
        }
        #expect(!reason.isEmpty)
    }

    @Test func closingOnARejectionDoesNotSayItAgain() async throws {
        let harness = PostHarness()
        harness.uploader.postError = callableError("INVALID_ARGUMENT", message: "That photo can't be posted.")
        let progress = PostProgress(center: harness.center)
        progress.start(posts: true)
        let asset = try #require(harness.post())
        progress.finished(.queued(asset))
        await harness.center.waitUntilIdle()
        #expect(harness.center.lastRejection != nil)
        progress.closing()
        #expect(harness.center.lastRejection == nil)
    }

    @Test(.timeLimit(.minutes(1))) func aPostDroppedWithoutAWordClosesThePreview() async throws {
        let harness = PostHarness()
        harness.uploader.holdPosts = true
        let progress = PostProgress(center: harness.center)
        progress.start(posts: true)
        let asset = try #require(harness.post())
        progress.finished(.queued(asset))
        await harness.waitForPostCalls(1)
        // The night turns incognito while the call is out: the post is taken down, with
        // neither "Posted" nor a reason.
        harness.event.incognito = true
        harness.uploader.releasePosts()
        await harness.center.waitUntilIdle()
        // The preview settles from a task of its own, a turn after the post leaves the
        // queue, and that turn isn't ordered against this test's: on a slow CI simulator
        // two yields went by with the button still on "Posting…". So wait until it settles;
        // only a real hang runs into the time limit.
        while progress.phase == .posting || progress.phase == .slow, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(progress.phase == .done)
    }

    /// The button plays the tap's haptic as it is touched. The photo written a moment later
    /// adds none of its own, or one tap would be felt twice; one that failed still warns.
    @Test func aPostOnItsWayAddsNoTickOfItsOwn() async {
        let harness = PostHarness()
        let app = TestApp()
        app.state.nightStore.sources.uid = { "me" }
        app.state.nightStore.events = [harness.event]
        app.state.profileStore.edit { $0.photoPostsNoticeSeen = true }
        var played: [String] = []
        let store = NightCameraStore(
            nights: app.state.nightStore, catalog: app.state.drinkCatalog, profile: app.state.profileStore,
            liveNight: app.state.liveNight, posting: harness.center, monitoring: harness.monitor,
            effects: .init(warmUpServer: {}, photoTaken: { _ in }, playHaptic: { played.append("\($0)") },
                           showToast: { _, _ in }))
        let shot = TakenShot(main: PostHarness.image(width: 60, height: 80), inset: nil,
                             stamp: PhotoStamp(drinkName: "Beer", drinkIcon: "beer-outline", drinkNumber: 1, bac: 0.02))

        let posted = await store.post(shot, on: harness.event)
        guard case .queued = posted else {
            Issue.record("Expected it queued, got \(posted)")
            return
        }
        // No longer the running night: kept on the phone.
        app.state.nightStore.events = []
        let kept = await store.post(shot, on: harness.event)
        guard case .savedPrivately = kept else {
            Issue.record("Expected it kept on the phone, got \(kept)")
            return
        }
        #expect(played.isEmpty)

        harness.saveFails = true
        await store.post(shot, on: harness.event)
        #expect(played == ["warning"])
        await harness.center.waitUntilIdle()
    }

    @Test func postedWaitsForTheCameraToGo() {
        let camera = UUID()
        var shown = 0
        NightCameraPresence.appeared(camera)
        NightCameraPresence.whenGone { shown += 1 }
        // Not over the camera.
        #expect(shown == 0)
        NightCameraPresence.disappeared(camera)
        #expect(shown == 1)
        // Shown once, not again.
        NightCameraPresence.disappeared(camera)
        #expect(shown == 1)
        // With no camera up: at once.
        NightCameraPresence.whenGone { shown += 1 }
        #expect(shown == 2)
    }

    @Test func aShotKeptOnThePhoneSaysSavedAndOneThatFailedClosesForItsToast() {
        let progress = PostProgress(center: PostHarness().center)
        progress.start(posts: false)
        progress.finished(.savedPrivately)
        #expect(progress.phase == .saved)
        progress.reset()
        #expect(progress.phase == .ready)
        progress.start(posts: true)
        progress.finished(.notSaved)
        #expect(progress.phase == .done)
    }

    @Test func theServerIsWokenAtMostOnceAMinute() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(PostWarmUp.isDue(last: nil, now: now))
        #expect(!PostWarmUp.isDue(last: now.addingTimeInterval(-30), now: now))
        #expect(PostWarmUp.isDue(last: now.addingTimeInterval(-60), now: now))
        // A clock set back never blocks it.
        #expect(PostWarmUp.isDue(last: now.addingTimeInterval(600), now: now))
    }

    // MARK: - Retry policy

    private func callableError(_ status: String?, message: String = "x") -> NSError {
        var info: [String: Any] = [NSLocalizedDescriptionKey: message]
        if let status { info[FirebaseManager.callableStatusKey] = status }
        return NSError(domain: "FirebaseManager", code: 400, userInfo: info)
    }

    @Test func notLiveYetRetriesOnlyTenMinutes() {
        #expect(PostRetryPolicy.classify(callableError("FAILED_PRECONDITION")) == .notLiveYet)
        #expect(PostRetryPolicy.next(after: .notLiveYet, attempts: 1, takenAt: takenAt, now: takenAt)
                == takenAt.addingTimeInterval(15))
        let nearlyOver = takenAt.addingTimeInterval(599)
        #expect(PostRetryPolicy.next(after: .notLiveYet, attempts: 9, takenAt: takenAt, now: nearlyOver)
                == nearlyOver.addingTimeInterval(60))
        #expect(PostRetryPolicy.next(after: .notLiveYet, attempts: 9, takenAt: takenAt,
                                     now: takenAt.addingTimeInterval(600)) == nil)
        #expect(PostRetryPolicy.next(after: .notLiveYet, attempts: 1, takenAt: takenAt,
                                     now: takenAt.addingTimeInterval(3600)) == nil)
    }

    @Test func transientBacksOffThenGivesUp() {
        // ABORTED is what a callable the owner paused answers (functions/switches.js).
        for status in ["RESOURCE_EXHAUSTED", "UNAVAILABLE", "ABORTED", "INTERNAL", nil] as [String?] {
            #expect(PostRetryPolicy.classify(callableError(status)) == .transient)
        }
        #expect(PostRetryPolicy.classify(URLError(.notConnectedToInternet)) == .transient)
        let delays = (1...6).compactMap { attempts in
            PostRetryPolicy.next(after: .transient, attempts: attempts, takenAt: takenAt, now: takenAt)?
                .timeIntervalSince(takenAt)
        }
        #expect(delays == [15, 60, 300, 900, 900, 900])
        #expect(PostRetryPolicy.next(after: .transient, attempts: 40, takenAt: takenAt,
                                     now: takenAt.addingTimeInterval(86_399)) != nil)
        #expect(PostRetryPolicy.next(after: .transient, attempts: 40, takenAt: takenAt,
                                     now: takenAt.addingTimeInterval(86_400)) == nil)
    }

    @Test func rejectedGivesUpAtOnce() {
        for status in ["OUT_OF_RANGE", "INVALID_ARGUMENT", "PERMISSION_DENIED"] {
            #expect(PostRetryPolicy.classify(callableError(status)) == .rejected)
        }
        #expect(PostRetryPolicy.next(after: .rejected, attempts: 1, takenAt: takenAt, now: takenAt) == nil)
        // Deletes: NOT_FOUND means already gone; only hiccups are tried again.
        #expect(!PostRetryPolicy.retriesDelete(after: callableError("NOT_FOUND")))
        #expect(!PostRetryPolicy.retriesDelete(after: callableError("PERMISSION_DENIED")))
        #expect(PostRetryPolicy.retriesDelete(after: callableError("UNAVAILABLE")))
        #expect(PostRetryPolicy.retriesDelete(after: URLError(.timedOut)))
    }

    @Test func aRejectionSaysWhyOnlyForOutOfRange() {
        // out-of-range passes the server's reason through.
        #expect(PhotoRejectionCopy.title(status: "OUT_OF_RANGE", serverMessage: "That's the photo limit for this night.")
                == "That's the photo limit for this night.")
        #expect(PhotoRejectionCopy.title(status: "OUT_OF_RANGE", serverMessage: "This night is over.")
                == "This night is over.")
        // Every other final error, or no reason at all, keeps the generic line.
        #expect(PhotoRejectionCopy.title(status: "INVALID_ARGUMENT", serverMessage: "mainJpegBase64 is too large")
                == "That photo can't be posted.")
        #expect(PhotoRejectionCopy.title(status: "PERMISSION_DENIED", serverMessage: "Blocked by SafeSearch")
                == "That photo can't be posted.")
        #expect(PhotoRejectionCopy.title(status: "OUT_OF_RANGE", serverMessage: "  ") == "That photo can't be posted.")
        #expect(PhotoRejectionCopy.title(status: "OUT_OF_RANGE", serverMessage: nil) == "That photo can't be posted.")
        // Read off the callable's error.
        #expect(PhotoRejectionCopy.title(for: callableError("OUT_OF_RANGE", message: "This night is over."))
                == "This night is over.")
        #expect(PhotoRejectionCopy.title(for: callableError("INVALID_ARGUMENT", message: "bad")) == "That photo can't be posted.")
    }

    // MARK: - Queue

    @Test func queueRoundTripsThroughJSON() async throws {
        let stored = PhotoPostQueue(
            queue: [
                QueuedPost(
                    photoId: "AbCdEfGhIjKlMnOpQrSt", localAssetId: "f00d/1800000000250-ab12cd34.jpg",
                    eventId: "night-1", startedAt: postStart, takenAt: Date(timeIntervalSince1970: 1_800_000_000.25),
                    drinkName: "IPA", drinkIcon: "beer-outline", drinkNumber: 3, bac: 0.052,
                    attempts: 2, nextAttemptAt: Date(timeIntervalSince1970: 1_800_000_060), state: .failed
                ),
                QueuedPost(
                    photoId: "ZyXwVuTsRqPoNmLkJiHg", localAssetId: "f00d/1800000005000-ef56ab78.jpg",
                    eventId: "night-1", startedAt: postStart, takenAt: Date(timeIntervalSince1970: 1_800_000_005),
                    drinkName: nil, drinkIcon: nil, drinkNumber: 0, bac: nil,
                    attempts: 0, nextAttemptAt: Date(timeIntervalSince1970: 1_800_000_005), state: .waiting
                )
            ],
            links: [PostLink(localAssetId: "f00d/1799999000000-00000000.jpg", startedAt: postStart,
                             photoId: "QwErTyUiOpAsDfGhJkLz")],
            pendingDeletes: [PendingDelete(startedAt: postStart, photoId: "MnBvCxZlKjHgFdSaPoIu")]
        )
        let data = try JSONEncoder().encode(stored)
        #expect(try JSONDecoder().decode(PhotoPostQueue.self, from: data) == stored)

        // Through the center's own file: a relaunch finds the queue, and a call the app
        // died during is due again.
        let harness = PostHarness()
        harness.uploader.holdPosts = true
        let asset = try #require(harness.post())
        await harness.waitForPostCalls(1)
        let relaunched = harness.makeCenter()
        let entry = try #require(relaunched.pending.first)
        #expect(relaunched.pending.count == 1)
        #expect(entry.localAssetId == asset.id)
        #expect(entry.photoId == harness.uploader.posted.first?.photoId)
        #expect(entry.state == .waiting)
        #expect(entry.attempts == 1)
        harness.uploader.releasePosts()
        await harness.center.waitUntilIdle()
    }

    @Test func deletingAQueuedPhotoCancelsItsUpload() async throws {
        let harness = PostHarness()
        let asset = try #require(harness.post())
        #expect(harness.center.pending.count == 1)
        #expect(harness.queuedJPEGs().count == 2)
        // Before the queue has had a turn to send it.
        await harness.center.delete(localAssetId: asset.id)
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.isEmpty)
        // It never went, so there is no post to delete.
        #expect(harness.uploader.deleted.isEmpty)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.deletedLocal == [asset.id])
        #expect(harness.queuedJPEGs().isEmpty)
        // And it stays cancelled after a relaunch.
        #expect(harness.makeCenter().pending.isEmpty)
    }

    @Test func deletingDuringAnUploadWaitsThenDeletesThePost() async throws {
        let harness = PostHarness()
        var notices: [PostedNotice] = []
        let watch = harness.center.didPost.sink { notices.append($0) }
        defer { watch.cancel() }
        harness.uploader.holdPosts = true
        let asset = try #require(harness.post())
        await harness.waitForPostCalls(1)
        let deletion = Task { await harness.center.delete(localAssetId: asset.id) }
        try await Task.sleep(for: .milliseconds(50))
        // The phone copy goes at once; the post waits for the call that is out.
        #expect(harness.deletedLocal == [asset.id])
        #expect(harness.uploader.deleted.isEmpty)
        harness.uploader.releasePosts()
        await deletion.value
        let sent = try #require(harness.uploader.posted.first)
        #expect(harness.uploader.deleted == [PendingDelete(startedAt: sent.startedAt, photoId: sent.photoId)])
        #expect(harness.uploader.posted.count == 1)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
        // Undone while it was going up: never "Posted", and no posted card.
        #expect(notices.isEmpty)
        #expect(harness.center.confirmed.isEmpty)
    }

    @Test func aRelaunchMidUploadResendsTheSameIdWithoutASecondToast() async throws {
        let harness = PostHarness()
        harness.uploader.holdPosts = true
        try #require(harness.post() != nil)
        await harness.waitForPostCalls(1)
        let first = try #require(harness.uploader.posted.first)

        // The app dies with the call out. The next launch sends the same photo again, and
        // the server answers a stored post as posted.
        let relaunched = harness.makeCenter()
        var notices: [PostedNotice] = []
        let watch = relaunched.didPost.sink { notices.append($0) }
        defer { watch.cancel() }
        harness.uploader.holdPosts = false
        relaunched.resume()
        await relaunched.waitUntilIdle()
        #expect(harness.uploader.posted.count == 2)
        #expect(harness.uploader.posted.last?.photoId == first.photoId)
        // Its card turns posted, without a toast about a shot from before the relaunch.
        #expect(relaunched.confirmed.map(\.id) == [first.photoId])
        #expect(relaunched.pending.isEmpty)
        #expect(notices.isEmpty)

        harness.uploader.releasePosts()
        await harness.center.waitUntilIdle()
    }

    @Test func anUploadedPhotoIsDeletedOnBothSides() async throws {
        let harness = PostHarness()
        let stamp = PhotoStamp(drinkName: "IPA", drinkIcon: "beer-outline", drinkNumber: 2, bac: 0.041)
        let asset = try #require(harness.post(stamp: stamp))
        await harness.center.waitUntilIdle()
        let sent = try #require(harness.uploader.posted.first)
        #expect(harness.uploader.posted.count == 1)
        #expect(PhotoPostId.isValid(sent.photoId))
        // The shared night's own `started_at`, so the server finds the night.
        let night = SharedNight.build(event: harness.event, entries: [], drinkTypes: [], points: [])
        #expect(sent.startedAt == night.startedAtMs)
        #expect(sent.takenAt == harness.now)
        #expect(sent.drinkName == "IPA")
        #expect(sent.drinkIcon == "beer-outline")
        #expect(sent.drinkNumber == 2)
        #expect(sent.bac == 0.041)
        #expect(sent.insetJpeg != nil)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)

        await harness.center.delete(localAssetId: asset.id)
        #expect(harness.deletedLocal == [asset.id])
        #expect(harness.uploader.deleted == [PendingDelete(startedAt: sent.startedAt, photoId: sent.photoId)])
    }

    @Test func incognitoNightDropsQueuedPosts() async throws {
        let harness = PostHarness()
        let asset = try #require(harness.post())
        #expect(harness.center.pending.count == 1)
        // The night turns incognito before the queue has had a turn.
        harness.event.incognito = true
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.isEmpty)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
        // Never sent, so nothing to delete; the photo stays on the phone.
        #expect(harness.uploader.deleted.isEmpty)
        #expect(harness.savedLocal == [asset.id])
        #expect(harness.deletedLocal.isEmpty)
        #expect(harness.makeCenter().pending.isEmpty)
    }

    @Test func incognitoNightSavesThePhotoButNeverQueuesIt() async {
        let harness = PostHarness()
        harness.event.incognito = true
        #expect(harness.post() == nil)
        #expect(harness.savedLocal.count == 1)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.isEmpty)
    }

    @Test func theCameraPathSavesAndQueuesTheShot() async throws {
        let harness = PostHarness()
        let back = PostHarness.image(width: 300, height: 400)
        let front = PostHarness.image(width: 90, height: 120)
        let stamp = PhotoStamp(drinkName: "IPA", drinkIcon: "beer-outline", drinkNumber: 1, bac: 0.02)
        let outcome = await harness.center.postCapture(main: back, inset: front, event: harness.event, stamp: stamp)
        guard case .queued(let saved) = outcome else {
            Issue.record("The shot wasn't queued")
            return
        }
        #expect(harness.savedLocal == [saved.id])
        #expect(harness.center.pending.map(\.localAssetId) == [saved.id])
        #expect(harness.queuedJPEGs().count == 2)
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.count == 1)
        #expect(harness.uploader.posted.first?.insetJpeg != nil)

        // Incognito: saved on the phone, never queued.
        harness.event.incognito = true
        let hidden = await harness.center.postCapture(main: back, inset: nil, event: harness.event, stamp: stamp)
        guard case .savedPrivately = hidden else {
            Issue.record("An incognito shot wasn't kept private")
            return
        }
        #expect(harness.savedLocal.count == 2)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.uploader.posted.count == 1)
    }

    @Test func aShotSavedButNotQueuedSaysSo() async throws {
        let harness = PostHarness()
        // A file where the queue's folder goes: the upload JPEGs can't be written.
        #expect(FileManager.default.createFile(atPath: harness.folder.path, contents: Data()))
        let stamp = PhotoStamp(drinkName: "IPA", drinkIcon: "beer-outline", drinkNumber: 1, bac: 0.02)
        let outcome = await harness.center.postCapture(
            main: PostHarness.image(width: 300, height: 400), inset: nil, event: harness.event, stamp: stamp
        )
        guard case .savedNotQueued = outcome else {
            Issue.record("A shot that couldn't be queued didn't say so")
            return
        }
        // Still in the night.
        #expect(harness.savedLocal.count == 1)
        #expect(harness.center.pending.isEmpty)
    }

    @Test func aShotThatCouldntBeSavedIsNotQueued() async {
        let harness = PostHarness()
        harness.saveFails = true
        let stamp = PhotoStamp(drinkName: "IPA", drinkIcon: "beer-outline", drinkNumber: 1, bac: 0.02)
        let outcome = await harness.center.postCapture(
            main: PostHarness.image(width: 300, height: 400), inset: nil, event: harness.event, stamp: stamp
        )
        guard case .notSaved = outcome else {
            Issue.record("A shot that couldn't be saved didn't say so")
            return
        }
        #expect(harness.savedLocal.isEmpty)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
    }

    @Test func aCaptureIsShrunkToTheNightsSizeBeforeItIsSaved() {
        let back = PostHarness.image(width: 1800, height: 2400)
        let made = CapturedJPEGs.make(main: back, inset: PostHarness.image(width: 90, height: 120), uploads: false)
        #expect(made.composite.size.width * made.composite.scale == 1620)
        #expect(made.composite.size.height * made.composite.scale == NightPhotoStore.maxSide)
        #expect(made.main == nil)
        #expect(made.inset == nil)
    }

    @Test func aRejectedPostIsAnnouncedOnceAndNeverRetried() async throws {
        let harness = PostHarness()
        harness.uploader.postError = callableError("OUT_OF_RANGE", message: "That's the photo limit for this night.")
        let asset = try #require(harness.post())
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.count == 1)
        #expect(harness.center.lastRejection?.post.localAssetId == asset.id)
        #expect(harness.center.lastRejection?.title == "That's the photo limit for this night.")
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
        // The photo stays on the phone.
        #expect(harness.deletedLocal.isEmpty)

        harness.center.lastRejection = nil   // the UI showed it
        harness.now = harness.now.addingTimeInterval(3600)
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.count == 1)
        #expect(harness.center.lastRejection == nil)
    }

    @Test func aTransientFailureWaitsItsTurnThenSendsTheSamePhotoId() async throws {
        let harness = PostHarness()
        harness.uploader.postError = callableError("UNAVAILABLE")
        try #require(harness.post() != nil)
        await harness.center.waitUntilIdle()
        let entry = try #require(harness.center.pending.first)
        #expect(entry.state == .waiting)
        #expect(entry.attempts == 1)
        #expect(entry.nextAttemptAt == harness.now.addingTimeInterval(15))
        #expect(harness.center.lastRejection == nil)

        harness.now = harness.now.addingTimeInterval(10)   // not due yet
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.count == 1)

        harness.uploader.postError = nil
        harness.now = harness.now.addingTimeInterval(10)   // due
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.map(\.photoId) == [entry.photoId, entry.photoId])
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
    }

    /// Runs `harness`'s one queued post out of its retries: the server says "not live yet"
    /// now, and again once its 10-minute window (from that first answer) is over.
    private func runOutOfRetries(_ harness: PostHarness) async {
        harness.uploader.postError = callableError("FAILED_PRECONDITION")
        await harness.center.waitUntilIdle()
        harness.now = harness.now.addingTimeInterval(601)   // the night never synced in time
        harness.center.makeDueNow()
        await harness.center.waitUntilIdle()
    }

    @Test func aPostThatCouldntGoIsSentAgainOnRetry() async throws {
        let harness = PostHarness()
        harness.uploader.postError = callableError("FAILED_PRECONDITION")
        let asset = try #require(harness.post())
        await runOutOfRetries(harness)
        #expect(harness.center.pending.first?.state == .failed)
        #expect(harness.uploader.posted.count == 2)
        // "Couldn't post" with Retry, not "That photo can't be posted."
        #expect(harness.center.lastRejection == nil)
        #expect(harness.queuedJPEGs().count == 2)

        harness.uploader.postError = nil
        harness.now = harness.now.addingTimeInterval(6)
        harness.center.retry(asset.id)
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.count == 3)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
    }

    @Test func comingBackOnlineSendsWaitingPostsNowButLeavesFailedOnes() async throws {
        let harness = PostHarness()
        // One that ran out of retries: "Couldn't post", which only Retry sends again.
        harness.uploader.postError = callableError("FAILED_PRECONDITION")
        let failedAsset = try #require(harness.post())
        await runOutOfRetries(harness)
        let failed = try #require(harness.center.pending.first)
        #expect(failed.state == .failed)
        #expect(harness.uploader.posted.count == 2)

        // One waiting out a back-off after the network dropped.
        harness.uploader.postError = callableError("UNAVAILABLE")
        harness.now = harness.now.addingTimeInterval(6)
        let waitingAsset = try #require(harness.post())
        await harness.center.waitUntilIdle()
        let waiting = try #require(harness.center.pending.first { $0.localAssetId == waitingAsset.id })
        #expect(waiting.state == .waiting)
        #expect(waiting.nextAttemptAt == harness.now.addingTimeInterval(15))
        #expect(harness.uploader.posted.count == 3)

        // Still inside the spacing: due now, but not sent before the 5 s are up.
        harness.uploader.postError = nil
        harness.now = harness.now.addingTimeInterval(2)
        harness.center.makeDueNow()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.count == 3)
        #expect(harness.center.pending.first { $0.localAssetId == waitingAsset.id }?.nextAttemptAt == harness.now)
        #expect(harness.center.nextWakeAt == harness.now.addingTimeInterval(3))

        // The network is back 6 s after the failure: well before the 15 s back-off ends.
        harness.now = harness.now.addingTimeInterval(4)
        harness.center.makeDueNow()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.count == 4)
        #expect(harness.uploader.posted.last?.photoId == waiting.photoId)
        // The failed one is untouched: still failed, never sent again.
        #expect(harness.center.pending == [failed])
        #expect(harness.center.pending.first?.localAssetId == failedAsset.id)
        #expect(harness.uploader.posted.filter { $0.photoId == failed.photoId }.count == 2)
    }

    @Test func aPostedPhotoShowsPostedFromTheServersAnswerUntilTheFeedHasIt() async throws {
        let harness = PostHarness()
        var notices: [PostedNotice] = []
        let watch = harness.center.didPost.sink { notices.append($0) }
        defer { watch.cancel() }
        let asset = try #require(harness.post())
        await harness.center.waitUntilIdle()
        let sent = try #require(harness.uploader.posted.first)
        // Out of the queue and posted at once, as the server answered: never "Posting…"
        // once it has posted, and the "Posted · Undo" toast goes with it.
        #expect(harness.center.pending.isEmpty)
        #expect(harness.center.confirmed.map(\.id) == [sent.photoId])
        #expect(notices == [PostedNotice(photoId: sent.photoId, localAssetId: asset.id)])
        // Its entry stands in as "Posted" until the feed shows the post itself (the feed
        // hides it once it does), and the card has the uploaded photo at once.
        #expect(harness.center.awaitingFeed.map(\.photoId) == [sent.photoId])
        let answered = try #require(harness.center.confirmed.first)
        #expect(harness.center.photoCache.image(for: answered.mainURL) != nil)
        // The feed shows it under its night until the listener has it.
        let shown = PhotoFeedOrdering.adding(confirmed: harness.center.confirmed, to: [:])
        #expect(shown["me_\(sent.startedAt)"]?.map(\.id) == [sent.photoId])

        // My night's listener brings it: its own copy takes over.
        harness.center.reconcile(with: [PhotoPost(
            id: sent.photoId, owner: "me", startedAt: sent.startedAt, takenAt: sent.takenAt,
            mainURL: URL(string: "https://storage.example.com/m.jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: 1, bac: nil
        )])
        #expect(harness.center.confirmed.isEmpty)
        #expect(harness.center.awaitingFeed.isEmpty)
    }

    @Test func aPostTheListenerShowsWhileItsCallIsOutStillSaysPostedOnce() async throws {
        let harness = PostHarness()
        var notices: [PostedNotice] = []
        let watch = harness.center.didPost.sink { notices.append($0) }
        defer { watch.cancel() }
        harness.uploader.holdPosts = true
        let asset = try #require(harness.post())
        await harness.waitForPostCalls(1)
        let sent = try #require(harness.uploader.posted.first)
        // The server stored it, and my night's listener brings it before the call answers.
        let delivered = PhotoPost(
            id: sent.photoId, owner: "me", startedAt: sent.startedAt, takenAt: sent.takenAt,
            mainURL: URL(string: "https://storage.example.com/listener-\(sent.photoId).jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: 1, bac: nil
        )
        harness.center.reconcile(with: [delivered])
        #expect(notices == [PostedNotice(photoId: sent.photoId, localAssetId: asset.id)])
        #expect(harness.center.pending.isEmpty)
        // Its card draws what was uploaded, at once.
        #expect(harness.center.photoCache.image(for: delivered.mainURL) != nil)

        // The call coming back says nothing more.
        harness.uploader.releasePosts()
        await harness.center.waitUntilIdle()
        #expect(notices.count == 1)
        #expect(harness.center.confirmed.isEmpty)
    }

    @Test func aPostWhoseAnswerCantBeReadStaysAsPostedUntilTheFeedShowsIt() async throws {
        let harness = PostHarness()
        harness.uploader.answersUnreadably = true
        let asset = try #require(harness.post())
        await harness.center.waitUntilIdle()
        let sent = try #require(harness.uploader.posted.first)
        // Its card stands in for the posted one ("Posted"): the card never blinks out.
        #expect(harness.center.pending.isEmpty)
        #expect(harness.center.confirmed.isEmpty)
        #expect(harness.center.awaitingFeed.map(\.localAssetId) == [asset.id])
        #expect(PhotoFeedOrdering.onTheirWay(pending: harness.center.pending,
                                             awaitingFeed: harness.center.awaitingFeed).map(\.photoId)
                == [sent.photoId])
    }

    @Test func deletingAPostedPhotoStopsShowingIt() async throws {
        let harness = PostHarness()
        let asset = try #require(harness.post())
        await harness.center.waitUntilIdle()
        #expect(harness.center.confirmed.count == 1)
        await harness.center.delete(localAssetId: asset.id)
        #expect(harness.center.confirmed.isEmpty)
        #expect(harness.uploader.deleted.count == 1)
    }

    @Test func aConfirmedPostKeepsItsPlaceInTheFeedOnce() {
        let post = PhotoPost(
            id: "p1", owner: "me", startedAt: 1_800_000_000_000, takenAt: Date(timeIntervalSince1970: 1_800_000_100),
            mainURL: URL(string: "https://storage.example.com/p1.jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: 1, bac: nil
        )
        // Already delivered by the listener: not added twice.
        let delivered = PhotoFeedOrdering.adding(confirmed: [post], to: ["me_1800000000000": [post]])
        #expect(delivered["me_1800000000000"]?.count == 1)
    }

    @Test func onTheirWayListsEachPostOnceOldestFirst() {
        func entry(_ id: String, _ seconds: TimeInterval, _ state: QueuedPost.State) -> QueuedPost {
            QueuedPost(photoId: id, localAssetId: "f00d/\(id).jpg", eventId: "night-1", startedAt: postStart,
                       takenAt: takenAt.addingTimeInterval(seconds), drinkName: nil, drinkIcon: nil,
                       drinkNumber: 1, bac: nil, attempts: 1, nextAttemptAt: takenAt, state: state)
        }
        let posted = entry("A", 0, .uploading)
        let waiting = entry("B", 10, .waiting)
        let both = entry("C", 20, .uploading)
        let merged = PhotoFeedOrdering.onTheirWay(pending: [waiting, both], awaitingFeed: [both, posted])
        #expect(merged.map(\.photoId) == ["A", "B", "C"])
    }

    @Test func theEmptyFeedWaitsForFriendsPhotosToAnswer() {
        // Friends' nights not known yet: an empty feed may just be loading.
        #expect(!PhotoFeedOrdering.friendPhotosLoaded(nightsKnown: false, friendNights: [], answered: []))
        // Known, but one night's photos haven't answered yet.
        #expect(!PhotoFeedOrdering.friendPhotosLoaded(nightsKnown: true, friendNights: ["a_1", "b_2"], answered: ["a_1"]))
        // Every one has (mine among them or not).
        #expect(PhotoFeedOrdering.friendPhotosLoaded(nightsKnown: true, friendNights: ["a_1", "b_2"],
                                                     answered: ["a_1", "b_2", "me_3"]))
        // No friend is out tonight: nothing to wait for.
        #expect(PhotoFeedOrdering.friendPhotosLoaded(nightsKnown: true, friendNights: [], answered: []))
    }

    @Test func aPostSeenOnMyNightLeavesTheQueue() async throws {
        let harness = PostHarness()
        harness.uploader.postError = callableError("UNAVAILABLE")
        let asset = try #require(harness.post())
        await harness.center.waitUntilIdle()
        let entry = try #require(harness.center.pending.first)
        harness.center.reconcile(with: [PhotoPost(
            id: entry.photoId, owner: "me", startedAt: entry.startedAt, takenAt: entry.takenAt,
            mainURL: URL(string: "https://storage.example.com/m.jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: 0, bac: nil
        )])
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
        // Still linked: deleting the photo deletes the post.
        await harness.center.delete(localAssetId: asset.id)
        #expect(harness.uploader.deleted == [PendingDelete(startedAt: entry.startedAt, photoId: entry.photoId)])
    }

    // MARK: - Surviving the app dying, and failing calls

    @Test func aDeleteWaitingOnAnUploadSurvivesARelaunch() async throws {
        let harness = PostHarness()
        harness.uploader.holdPosts = true
        let asset = try #require(harness.post())
        await harness.waitForPostCalls(1)
        let sent = try #require(harness.uploader.posted.first)
        let target = PendingDelete(startedAt: sent.startedAt, photoId: sent.photoId)
        let deletion = Task { await harness.center.delete(localAssetId: asset.id) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.uploader.deleteCalls == 0)
        // The delete is on disk while it waits for the call that is out.
        #expect(try harness.storedQueue().pendingDeletes == [target])
        #expect(try harness.storedQueue().queue.isEmpty)

        // The app dies here; the next launch deletes the post and doesn't post it again.
        let relaunched = harness.makeCenter()
        relaunched.resume()
        await relaunched.waitUntilIdle()
        #expect(harness.uploader.deleted == [target])
        #expect(harness.uploader.posted.count == 1)
        #expect(relaunched.pending.isEmpty)
        #expect(try harness.storedQueue().pendingDeletes.isEmpty)

        harness.uploader.releasePosts()
        await deletion.value
    }

    @Test func aFailedDeleteWakesTheQueueToTryAgain() async throws {
        let harness = PostHarness()
        let asset = try #require(harness.post())
        await harness.center.waitUntilIdle()
        let sent = try #require(harness.uploader.posted.first)
        let target = PendingDelete(startedAt: sent.startedAt, photoId: sent.photoId)
        #expect(harness.center.nextWakeAt == nil)   // nothing left to do

        harness.uploader.deleteError = callableError("UNAVAILABLE")
        await harness.center.delete(localAssetId: asset.id)
        #expect(harness.uploader.deleteCalls == 1)
        #expect(try harness.storedQueue().pendingDeletes == [target])
        #expect(harness.center.nextWakeAt == harness.now.addingTimeInterval(60))

        // The wake comes (it calls resume) and the delete fails again: a longer wait.
        harness.now = harness.now.addingTimeInterval(60)
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.deleteCalls == 2)
        #expect(harness.center.nextWakeAt == harness.now.addingTimeInterval(300))

        // The next wake goes through.
        harness.uploader.deleteError = nil
        harness.now = harness.now.addingTimeInterval(300)
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.deleted == [target])
        #expect(try harness.storedQueue().pendingDeletes.isEmpty)
        #expect(harness.center.nextWakeAt == nil)
    }

    @Test func aStoredPostWithAnUnreadableAnswerCountsAsPosted() async throws {
        let harness = PostHarness()
        harness.uploader.answersUnreadably = true
        let asset = try #require(harness.post())
        await harness.center.waitUntilIdle()
        let sent = try #require(harness.uploader.posted.first)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
        #expect(try harness.storedQueue().links
                == [PostLink(localAssetId: asset.id, startedAt: sent.startedAt, photoId: sent.photoId)])

        // Never sent again.
        harness.now = harness.now.addingTimeInterval(3600)
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.count == 1)

        // Linked: deleting the photo deletes the post.
        await harness.center.delete(localAssetId: asset.id)
        #expect(harness.uploader.deleted == [PendingDelete(startedAt: sent.startedAt, photoId: sent.photoId)])
    }

    @Test func anUnreadableQueueIsNeverOverwritten() async throws {
        let harness = PostHarness()
        let startedAt = SharedNight.ms(harness.event.startTime)
        let waiting = QueuedPost(
            photoId: "AbCdEfGhIjKlMnOpQrSt", localAssetId: "f00d/1800000000000-0.jpg",
            eventId: harness.event.id, startedAt: startedAt, takenAt: harness.now,
            drinkName: "IPA", drinkIcon: "beer-outline", drinkNumber: 1, bac: nil,
            attempts: 0, nextAttemptAt: harness.now, state: .waiting
        )
        let link = PostLink(localAssetId: waiting.localAssetId, startedAt: startedAt, photoId: waiting.photoId)
        try harness.store(PhotoPostQueue(queue: [waiting], links: [link]))
        let onDisk = try Data(contentsOf: harness.queueFile)

        // Launched before the first unlock: the queue is there but can't be read.
        harness.queueReadable = false
        let center = harness.relaunch()
        #expect(center.pending.isEmpty)
        await center.delete(localAssetId: "f00d/elsewhere.jpg")   // would save
        center.resume()                                           // tries to read again
        await center.waitUntilIdle()
        #expect(try Data(contentsOf: harness.queueFile) == onDisk)
        #expect(harness.uploader.posted.isEmpty)

        // Unlocked: the next resume reads it and sends what was waiting.
        harness.queueReadable = true
        center.resume()
        await center.waitUntilIdle()
        #expect(harness.uploader.posted.map(\.photoId) == [waiting.photoId])
        #expect(center.pending.isEmpty)
        let after = try harness.storedQueue()
        #expect(after.queue.isEmpty)
        #expect(after.links == [link])
    }

    @Test func aCorruptQueueIsMovedAsideNotOverwritten() async throws {
        let harness = PostHarness()
        let garbage = Data("{\"queue\": [nope".utf8)
        try FileManager.default.createDirectory(at: harness.folder, withIntermediateDirectories: true)
        try garbage.write(to: harness.queueFile)

        let center = harness.relaunch()
        #expect(center.pending.isEmpty)
        let aside = harness.files().filter { $0.hasPrefix("queue-unreadable-") }
        #expect(aside.count == 1)
        let asideFile = try #require(aside.first.map { harness.folder.appendingPathComponent($0) })
        #expect(try Data(contentsOf: asideFile) == garbage)

        // The center carries on with a fresh queue; the moved file is left alone.
        let asset = try #require(harness.post())
        #expect(try harness.storedQueue().links.map(\.localAssetId) == [asset.id])
        #expect(try Data(contentsOf: asideFile) == garbage)
        await harness.center.waitUntilIdle()
    }

    // MARK: - Dual camera layout

    @Test func insetRectIsTwentyEightPercentAtTopLeft() {
        let rect = DualCaptureLayout.insetRect(in: CGSize(width: 1440, height: 1920))
        #expect(abs(rect.width - 403.2) < 0.0001)
        #expect(abs(rect.height - 537.6) < 0.0001)
        // 16 pt on a 360-pt-wide post, scaled to 1440 px.
        #expect(rect.origin == CGPoint(x: 64, y: 64))
    }

    @Test func compositeKeepsTheBigPhotosSize() {
        let back = PostHarness.image(width: 360, height: 480)
        let front = PostHarness.image(width: 90, height: 120)
        let composite = DualCaptureLayout.composite(main: back, inset: front)
        #expect(composite !== back)
        #expect(composite.size == back.size)
        #expect(composite.scale == back.scale)
    }

    @Test func compositeWithoutASmallPhotoIsTheBigOne() {
        let back = PostHarness.image(width: 360, height: 480)
        #expect(DualCaptureLayout.composite(main: back, inset: nil) === back)
    }

    // MARK: - Photo feed ordering

    private let feedBase = Date(timeIntervalSince1970: 1_800_000_000)

    private func feedProfile(_ uid: String) -> FriendProfile {
        FriendProfile(uid: uid, username: uid, photoURL: nil, avatarColor: "#fff")
    }

    /// Expires a day after its end (or start, while live) unless `expires` says otherwise.
    private func feedNight(start: Date, end: Date? = nil, expires: Date? = nil) -> SharedNight {
        SharedNight(
            startedAt: start, endedAt: end, lastDrinkAt: end ?? start,
            expiresAt: expires ?? (end ?? start).addingTimeInterval(SharedNight.lifetime),
            samples: [0], drinks: []
        )
    }

    private func feedItem(_ uid: String, _ night: SharedNight) -> FeedItem {
        FeedItem(profile: feedProfile(uid), night: night)
    }

    /// A post on `item`'s night, taken `minutes` after `feedBase`.
    private func feedPhoto(_ id: String, on item: FeedItem, minutes: Double) -> PhotoPost {
        PhotoPost(
            id: id, owner: item.profile.uid, startedAt: item.night.startedAtMs,
            takenAt: feedBase.addingTimeInterval(minutes * 60),
            mainURL: URL(string: "https://example.com/\(id).jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: 1, bac: nil
        )
    }

    @Test func newestPhotoFirstAcrossFriends() {
        let a = feedItem("a", feedNight(start: feedBase))
        let b = feedItem("b", feedNight(start: feedBase.addingTimeInterval(600)))
        let me = feedItem("me", feedNight(start: feedBase.addingTimeInterval(300)))
        let gone = feedItem("c", feedNight(start: feedBase))
        let posts = [
            a.id: [feedPhoto("a2", on: a, minutes: 50), feedPhoto("a1", on: a, minutes: 10)],
            b.id: [feedPhoto("b1", on: b, minutes: 30)],
            me.id: [feedPhoto("m1", on: me, minutes: 40)],
            // A night FriendsStore no longer shows: its posts don't either.
            gone.id: [feedPhoto("c1", on: gone, minutes: 60)]
        ]

        let items = PhotoFeedOrdering.items(posts: posts, nights: [a, b], mine: [me], hidden: [], blocked: [])

        #expect(items.map(\.id) == ["a2", "m1", "b1", "a1"])
        #expect(items.map(\.isMine) == [false, true, false, false])
        #expect(items.map(\.profile.uid) == ["a", "me", "b", "a"])
        #expect(items.map(\.night.startedAtMs) == [a, me, b, a].map(\.night.startedAtMs))
    }

    @Test func hiddenAndBlockedAreDropped() {
        let a = feedItem("a", feedNight(start: feedBase))
        let b = feedItem("b", feedNight(start: feedBase))
        let posts = [
            a.id: [feedPhoto("a2", on: a, minutes: 20), feedPhoto("a1", on: a, minutes: 10)],
            b.id: [feedPhoto("b1", on: b, minutes: 30)]
        ]

        let items = PhotoFeedOrdering.items(posts: posts, nights: [a, b], mine: [],
                                            hidden: ["a2"], blocked: ["b"])

        #expect(items.map(\.id) == ["a1"])
    }

    @Test func endedCopyKeepsItsPhotos() {
        let profile = feedProfile("a")
        let live = feedNight(start: feedBase)
        let ended = feedNight(start: feedBase, end: feedBase.addingTimeInterval(3 * 3600))
        let newer = feedNight(start: feedBase.addingTimeInterval(5 * 3600))
        let before = FeedOrdering.merge(profile: profile, main: live, ended: [])
        // A newer night replaced it in the main doc; it lives on as an ended copy.
        let after = FeedOrdering.merge(profile: profile, main: newer, ended: [ended])
        let key = "a_\(live.startedAtMs)"
        #expect(before.map(\.id) == [key])
        #expect(after.map(\.id).contains(key))

        let posts = [key: [feedPhoto("p1", on: before[0], minutes: 20)]]
        let items = PhotoFeedOrdering.items(posts: posts, nights: after, mine: [], hidden: [], blocked: [])

        #expect(items.map(\.id) == ["p1"])
        #expect(items.first?.night.endedAt == ended.endedAt)
    }

    @Test func liveRowLiveFirstThenRecentlyEnded() {
        let now = feedBase.addingTimeInterval(30 * 3600)
        let hour: TimeInterval = 3600
        let olderLive = feedItem("b", feedNight(start: now - 3 * hour))
        let newerLive = feedItem("a", feedNight(start: now - 1 * hour))
        let endedEarlier = feedItem("c", feedNight(start: now - 8 * hour, end: now - 2 * hour))
        let endedLater = feedItem("d", feedNight(start: now - 4 * hour, end: now - 0.5 * hour))
        // Ended more than 24 hours ago, though not expired yet.
        let endedLongAgo = feedItem("e", feedNight(start: now - 30 * hour, end: now - 25 * hour,
                                                   expires: now + hour))
        let expired = feedItem("f", feedNight(start: now - 26 * hour, expires: now - hour))

        let row = PhotoFeedOrdering.liveRow(
            nights: [endedEarlier, olderLive, endedLongAgo, endedLater, expired, newerLive], now: now
        )

        #expect(row.map(\.profile.uid) == ["a", "b", "d", "c"])
    }

    @Test func liveRowOneEntryPerFriend() {
        let now = feedBase.addingTimeInterval(30 * 3600)
        let hour: TimeInterval = 3600
        let aLive = feedItem("a", feedNight(start: now - 1 * hour))
        let aEnded = feedItem("a", feedNight(start: now - 6 * hour, end: now - 2 * hour))
        let bRecent = feedItem("b", feedNight(start: now - 4 * hour, end: now - 1 * hour))
        let bOlder = feedItem("b", feedNight(start: now - 12 * hour, end: now - 5 * hour))

        let row = PhotoFeedOrdering.liveRow(nights: [aEnded, bOlder, aLive, bRecent], now: now)

        #expect(row.map(\.id) == [aLive.id, bRecent.id])
    }

    // MARK: - Post status

    private let statusNow = Date(timeIntervalSince1970: 1_800_000_000)

    private func status(minutesAgo: Double, live: Bool) -> String {
        PostStatusLabel.text(takenAt: statusNow.addingTimeInterval(-minutesAgo * 60), nightIsLive: live, now: statusNow)
    }

    @Test func liveStatusShowsMinutes() {
        #expect(status(minutesAgo: 4.3, live: true) == "● Live · 4m")
        #expect(status(minutesAgo: 59.9, live: true) == "● Live · 59m")
        // Past an hour, whole hours.
        #expect(status(minutesAgo: 125, live: true) == "● Live · 2h")
    }

    @Test func endedStatusShowsHoursAgo() {
        #expect(status(minutesAgo: 3 * 60 + 20, live: false) == "3h ago")
        #expect(status(minutesAgo: 12, live: false) == "12m ago")
    }

    @Test func justNowUnderAMinute() {
        #expect(status(minutesAgo: 0.98, live: true) == "● Live · just now")
        #expect(status(minutesAgo: 0.98, live: false) == "just now")
        // A phone clock a little behind the poster's never shows a negative time.
        #expect(status(minutesAgo: -0.5, live: false) == "just now")
    }

    @Test func spokenStatusSaysTheWordsOut() {
        let now = statusNow
        #expect(PostStatusLabel.spokenText(takenAt: now.addingTimeInterval(-4 * 60), nightIsLive: true, now: now)
                == "live, 4 minutes ago")
        #expect(PostStatusLabel.spokenText(takenAt: now.addingTimeInterval(-60), nightIsLive: false, now: now)
                == "1 minute ago")
        #expect(PostStatusLabel.spokenText(takenAt: now.addingTimeInterval(-3 * 3600), nightIsLive: false, now: now)
                == "3 hours ago")
        #expect(PostStatusLabel.spokenText(takenAt: now.addingTimeInterval(-20), nightIsLive: true, now: now)
                == "live, just now")
    }

    // MARK: - Sign-out

    @Test func signingOutDropsQueuedPostsAndTheirFiles() async throws {
        let harness = PostHarness()
        let asset = try #require(harness.post())
        #expect(harness.queuedJPEGs().count == 2)

        // Before the queue has had a turn: nothing of this account may go under the next.
        harness.center.signOut()
        #expect(harness.center.pending.isEmpty)
        #expect(harness.files().isEmpty)
        // The photo itself stays in its night.
        #expect(harness.deletedLocal.isEmpty)
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.isEmpty)
        #expect(harness.makeCenter().pending.isEmpty)

        // The link went too: deleting the photo afterwards sends nothing.
        await harness.center.delete(localAssetId: asset.id)
        #expect(harness.deletedLocal == [asset.id])
        #expect(harness.uploader.deleteCalls == 0)
    }

    @Test func signingOutDropsKeptDeletes() async throws {
        let harness = PostHarness()
        let asset = try #require(harness.post())
        await harness.center.waitUntilIdle()
        harness.uploader.deleteError = callableError("UNAVAILABLE")
        await harness.center.delete(localAssetId: asset.id)
        #expect(try harness.storedQueue().pendingDeletes.count == 1)
        #expect(harness.center.nextWakeAt != nil)

        harness.center.signOut()
        #expect(harness.center.nextWakeAt == nil)
        #expect(harness.files().isEmpty)
        harness.uploader.deleteError = nil
        harness.now = harness.now.addingTimeInterval(900)
        harness.center.resume()
        await harness.center.waitUntilIdle()
        // Nor after a relaunch.
        let relaunched = harness.makeCenter()
        relaunched.resume()
        await relaunched.waitUntilIdle()
        #expect(harness.uploader.deleteCalls == 1)
        #expect(harness.uploader.deleted.isEmpty)
    }

    // MARK: - Profile keys

    @Test func defaultsAreNotWritten() {
        let intents = ProfilePhotoKeys.intents(showBAC: true, noticeSeen: false)
        #expect(intents["show_bac_on_photos"] == .delete)
        #expect(intents["photo_posts_notice_seen"] == .delete)
    }

    @Test func changedValuesAreWritten() {
        let intents = ProfilePhotoKeys.intents(showBAC: false, noticeSeen: true)
        #expect(intents["show_bac_on_photos"] == .set(false))
        #expect(intents["photo_posts_notice_seen"] == .set(true))
    }

    @Test func reenablingBACDeletesTheOverride() {
        let off = ProfilePhotoKeys.intents(showBAC: false, noticeSeen: true)
        #expect(off["show_bac_on_photos"] == .set(false))
        let on = ProfilePhotoKeys.intents(showBAC: true, noticeSeen: true)
        #expect(on["show_bac_on_photos"] == .delete)
    }

    @Test func olderStoredProfileLacksTheKeysAndGetsDefaults() throws {
        let older = try #require(#"{"sex":"Male","weightKg":70,"incognitoByDefault":true}"#.data(using: .utf8))
        let decoded = try JSONDecoder().decode(UserProfile.self, from: older)
        #expect(decoded.showBACOnPhotos)
        #expect(!decoded.photoPostsNoticeSeen)
        #expect(decoded.incognitoByDefault)
    }

    @Test func profileDecodesMissingKeysToDefaults() {
        let decoded = ProfilePhotoKeys.decode(from: [:])
        #expect(decoded.showBAC)
        #expect(!decoded.noticeSeen)
        let profile = UserProfile()
        #expect(profile.showBACOnPhotos)
        #expect(!profile.photoPostsNoticeSeen)
        let stored = ProfilePhotoKeys.decode(from: ["show_bac_on_photos": false, "photo_posts_notice_seen": true])
        #expect(!stored.showBAC)
        #expect(stored.noticeSeen)
    }

    // MARK: - One-time notice

    @Test func theNoticeIsOwedOnlyOnAPostingNightUntilAnswered() {
        #expect(PhotoNoticeGate.mustShow(isIncognito: false, hasUsername: true, seen: false))
        #expect(!PhotoNoticeGate.mustShow(isIncognito: false, hasUsername: true, seen: true))
        // An incognito night posts nothing, so nothing needs saying yet.
        #expect(!PhotoNoticeGate.mustShow(isIncognito: true, hasUsername: true, seen: false))
        #expect(!PhotoNoticeGate.mustShow(isIncognito: true, hasUsername: true, seen: true))
        // Nor does an account without a username: its photos stay on the phone.
        #expect(!PhotoNoticeGate.mustShow(isIncognito: false, hasUsername: false, seen: false))
    }

    @Test func theShutterIsOffWhileTheNoticeIsOwed() {
        // A ready camera still can't shoot before "Got it": the first photo can't post unseen.
        #expect(!PhotoNoticeGate.shutterEnabled(cameraReady: true, isIncognito: false, hasUsername: true, seen: false))
        #expect(PhotoNoticeGate.shutterEnabled(cameraReady: true, isIncognito: false, hasUsername: true, seen: true))
        #expect(PhotoNoticeGate.shutterEnabled(cameraReady: true, isIncognito: true, hasUsername: true, seen: false))
        // No username: nothing posts, so no notice stands in the way.
        #expect(PhotoNoticeGate.shutterEnabled(cameraReady: true, isIncognito: false, hasUsername: false, seen: false))
        // Nor can a camera that isn't ready, notice or not.
        #expect(!PhotoNoticeGate.shutterEnabled(cameraReady: false, isIncognito: true, hasUsername: true, seen: true))
        #expect(!PhotoNoticeGate.shutterEnabled(cameraReady: false, isIncognito: false, hasUsername: true, seen: true))
    }

    // MARK: - No username

    @Test func withoutAUsernameNothingPostsAndTheCameraSaysSo() {
        #expect(PhotoPosting.posts(isIncognito: false, hasUsername: true))
        #expect(!PhotoPosting.posts(isIncognito: false, hasUsername: false))
        #expect(!PhotoPosting.posts(isIncognito: true, hasUsername: true))
        #expect(PhotoPosting.privateLine(isIncognito: false, hasUsername: true) == nil)
        #expect(PhotoPosting.privateLine(isIncognito: false, hasUsername: false)
                == "Pick a username to post · photos stay on your phone")
        #expect(PhotoPosting.privateLine(isIncognito: true, hasUsername: false)
                == "Incognito · photos stay on your phone")
    }

    @Test func aShotWithoutAUsernameStaysOnThePhone() async {
        let harness = PostHarness()
        harness.identity = .noUsername
        let stamp = PhotoStamp(drinkName: "IPA", drinkIcon: "beer-outline", drinkNumber: 1, bac: 0.02)
        let outcome = await harness.center.postCapture(
            main: PostHarness.image(width: 300, height: 400), inset: nil, event: harness.event, stamp: stamp
        )
        guard case .savedPrivately = outcome else {
            Issue.record("A shot without a username wasn't kept private")
            return
        }
        #expect(harness.savedLocal.count == 1)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
        // The other way in, too.
        #expect(harness.post() == nil)
        #expect(harness.center.pending.isEmpty)
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.isEmpty)
    }

    @Test func photosQueuedBeforeAUsernameNeverPost() async throws {
        let harness = PostHarness()
        // Queued while the account looked able to post, before the queue had a turn.
        let asset = try #require(harness.post())
        harness.identity = .noUsername
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.isEmpty)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
        // Without a word, and the photo stays in the night.
        #expect(harness.center.lastRejection == nil)
        #expect(harness.deletedLocal.isEmpty)
        #expect(harness.savedLocal == [asset.id])

        // Picking a username later posts none of it.
        harness.identity = .username
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.isEmpty)
        #expect(harness.makeCenter().pending.isEmpty)
    }

    @Test func onlyAProfileKnownToHaveNoUsernameStopsPosting() {
        #expect(PostingIdentity.username.mayPost)
        // Not loaded yet (the lock-screen camera's cold launch): photos may post.
        #expect(PostingIdentity.unknown.mayPost)
        #expect(!PostingIdentity.noUsername.mayPost)
        // So the camera reads as usual and the one-time notice is owed until answered.
        let unknown = PostingIdentity.unknown.mayPost
        #expect(PhotoPosting.privateLine(isIncognito: false, hasUsername: unknown) == nil)
        #expect(PhotoNoticeGate.mustShow(isIncognito: false, hasUsername: unknown, seen: false))
        #expect(!PhotoNoticeGate.shutterEnabled(cameraReady: true, isIncognito: false, hasUsername: unknown, seen: false))
    }

    @Test func aShotBeforeMyProfileAnswersIsQueuedAndPosts() async throws {
        let harness = PostHarness()
        // Cold start from the lock-screen camera: my profile hasn't answered yet.
        harness.identity = .unknown
        let stamp = PhotoStamp(drinkName: "IPA", drinkIcon: "beer-outline", drinkNumber: 1, bac: 0.02)
        let outcome = await harness.center.postCapture(
            main: PostHarness.image(width: 300, height: 400), inset: nil, event: harness.event, stamp: stamp
        )
        guard case .queued(let saved) = outcome else {
            Issue.record("A shot before the profile answered wasn't queued")
            return
        }
        #expect(harness.center.pending.map(\.localAssetId) == [saved.id])
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.count == 1)
        #expect(harness.center.pending.isEmpty)
    }

    @Test func aShotBeforeMyProfileAnswersWithoutAUsernameNeverPosts() async throws {
        // Sent before the profile answered: the server says "Pick a username first."
        let refused = PostHarness()
        refused.identity = .unknown
        refused.uploader.postError = callableError("PERMISSION_DENIED", message: "Pick a username first.")
        let asset = try #require(refused.post())
        await refused.center.waitUntilIdle()
        #expect(refused.uploader.posted.count == 1)
        #expect(refused.center.pending.isEmpty)
        #expect(refused.queuedJPEGs().isEmpty)
        // Without a word, and the photo stays in the night.
        #expect(refused.center.lastRejection == nil)
        #expect(refused.deletedLocal.isEmpty)
        #expect(refused.savedLocal == [asset.id])

        // The profile answers with no username before the queue has had its turn: dropped
        // unsent.
        let dropped = PostHarness()
        dropped.identity = .unknown
        try #require(dropped.post() != nil)
        dropped.identity = .noUsername
        await dropped.center.waitUntilIdle()
        #expect(dropped.uploader.posted.isEmpty)
        #expect(dropped.center.pending.isEmpty)
        #expect(dropped.center.nextWakeAt == nil)
    }

    @Test func theServerAskingForAUsernameDropsThePostQuietly() async throws {
        #expect(PostRetryPolicy.classify(callableError("PERMISSION_DENIED", message: "Pick a username first."))
                == .noUsername)
        // The backend before it answered failed-precondition with the same words.
        #expect(PostRetryPolicy.classify(callableError("FAILED_PRECONDITION", message: "Pick a username first."))
                == .noUsername)
        #expect(PostRetryPolicy.next(after: .noUsername, attempts: 1, takenAt: takenAt, now: takenAt) == nil)

        let harness = PostHarness()
        harness.uploader.postError = callableError("PERMISSION_DENIED", message: "Pick a username first.")
        let asset = try #require(harness.post())
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.count == 1)
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
        // No "That photo can't be posted." for a photo that was never going to post.
        #expect(harness.center.lastRejection == nil)
        #expect(harness.deletedLocal.isEmpty)
        #expect(harness.savedLocal == [asset.id])
    }

    // MARK: - A post that lands after its night went

    @Test func aPostThatLandsAfterItsNightTurnedIncognitoIsTakenDown() async throws {
        let harness = PostHarness()
        harness.uploader.holdPosts = true
        let asset = try #require(harness.post())
        await harness.waitForPostCalls(1)
        // The night turns incognito while the call is out, and the call then goes through.
        harness.event.incognito = true
        harness.uploader.releasePosts()
        await harness.center.waitUntilIdle()
        let sent = try #require(harness.uploader.posted.first)
        #expect(harness.uploader.deleted == [PendingDelete(startedAt: sent.startedAt, photoId: sent.photoId)])
        #expect(harness.center.pending.isEmpty)
        #expect(harness.center.awaitingFeed.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
        // The photo stays on the phone, no longer linked to a post.
        #expect(harness.deletedLocal.isEmpty)
        let mine = PhotoPost(
            id: sent.photoId, owner: "me", startedAt: sent.startedAt, takenAt: sent.takenAt,
            mainURL: URL(string: "https://storage.example.com/m.jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: 1, bac: nil
        )
        #expect(!harness.center.isOnThisPhone(mine))
        #expect(harness.savedLocal == [asset.id])
    }

    @Test func aPostThatLandsAfterItsNightWasDeletedIsTakenDown() async throws {
        let harness = PostHarness()
        harness.uploader.holdPosts = true
        try #require(harness.post() != nil)
        await harness.waitForPostCalls(1)
        harness.nightGone = true
        harness.uploader.releasePosts()
        await harness.center.waitUntilIdle()
        let sent = try #require(harness.uploader.posted.first)
        #expect(harness.uploader.deleted == [PendingDelete(startedAt: sent.startedAt, photoId: sent.photoId)])
        #expect(harness.center.awaitingFeed.isEmpty)
    }

    // MARK: - Failed-precondition window

    @Test func theNotLiveYetWindowCountsFromTheFirstAnswer() {
        // Taken 15 minutes before the server first said "not live yet": still retried.
        let firstAnswer = takenAt.addingTimeInterval(900)
        #expect(PostRetryPolicy.next(after: .notLiveYet, attempts: 1, takenAt: takenAt,
                                     notLiveYetSince: firstAnswer, now: firstAnswer)
                == firstAnswer.addingTimeInterval(15))
        let nearlyOver = firstAnswer.addingTimeInterval(599)
        #expect(PostRetryPolicy.next(after: .notLiveYet, attempts: 2, takenAt: takenAt,
                                     notLiveYetSince: firstAnswer, now: nearlyOver)
                == nearlyOver.addingTimeInterval(30))
        #expect(PostRetryPolicy.next(after: .notLiveYet, attempts: 3, takenAt: takenAt,
                                     notLiveYetSince: firstAnswer, now: firstAnswer.addingTimeInterval(600)) == nil)
    }

    @Test func aPhotoTakenOfflineLongAgoStillGetsItsWindow() async throws {
        let harness = PostHarness()
        // Offline: the first call never reaches the server.
        harness.uploader.postError = URLError(.notConnectedToInternet)
        try #require(harness.post() != nil)
        await harness.center.waitUntilIdle()
        #expect(harness.center.pending.first?.state == .waiting)

        // Back online 20 minutes later, before my shared night has synced.
        harness.now = harness.now.addingTimeInterval(1200)
        harness.uploader.postError = callableError("FAILED_PRECONDITION", message: "Start a night to post.")
        harness.center.makeDueNow()
        await harness.center.waitUntilIdle()
        let entry = try #require(harness.center.pending.first)
        #expect(entry.state == .waiting)
        #expect(entry.notLiveYetSince == harness.now)
        #expect(entry.nextAttemptAt == harness.now.addingTimeInterval(30))

        // The night syncs: it posts.
        harness.uploader.postError = nil
        harness.now = harness.now.addingTimeInterval(30)
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.count == 3)
        #expect(harness.center.pending.isEmpty)
    }

    // MARK: - Photos that didn't post

    private func queued(_ id: String, event: String = "night-1", hoursAgo: Double = 1,
                        _ state: QueuedPost.State = .failed) -> QueuedPost {
        QueuedPost(photoId: id, localAssetId: "f00d/\(id).jpg", eventId: event, startedAt: postStart,
                   takenAt: takenAt.addingTimeInterval(-hoursAgo * 3600), drinkName: nil, drinkIcon: nil,
                   drinkNumber: 1, bac: nil, attempts: 1, nextAttemptAt: takenAt, state: state)
    }

    @Test func failuresOfEndedNightsFoldIntoOneRow() {
        let liveFailure = queued("A", event: "night-1", hoursAgo: 1)
        let oldFailure = queued("B", event: "night-1", hoursAgo: 13)
        let endedFailure = queued("C", event: "night-0", hoursAgo: 2)
        let posting = queued("D", event: "night-0", hoursAgo: 2, .waiting)
        let split = PhotoFeedOrdering.splitPending([liveFailure, oldFailure, endedFailure, posting],
                                                   activeEventId: "night-1", now: takenAt)
        // The running night's recent failure keeps its full card; a posting one always does.
        #expect(split.cards.map(\.photoId) == ["A", "D"])
        #expect(split.collapsed.map(\.photoId) == ["B", "C"])
        // No night running: every failure folds.
        let none = PhotoFeedOrdering.splitPending([liveFailure], activeEventId: nil, now: takenAt)
        #expect(none.cards.isEmpty)
        #expect(none.collapsed.map(\.photoId) == ["A"])
        #expect(FailedPostsCopy.title(count: 1) == "1 photo didn't post")
        #expect(FailedPostsCopy.title(count: 3) == "3 photos didn't post")
    }

    @Test func discardKeepsThePhotoAndNeverSendsAgain() async throws {
        let harness = PostHarness()
        harness.uploader.postError = callableError("FAILED_PRECONDITION")
        let asset = try #require(harness.post())
        await runOutOfRetries(harness)
        #expect(harness.center.pending.first?.state == .failed)
        #expect(harness.uploader.posted.count == 2)

        harness.center.discard(localAssetIds: [asset.id])
        #expect(harness.center.pending.isEmpty)
        #expect(harness.queuedJPEGs().isEmpty)
        // The photo stays in the night on this phone.
        #expect(harness.deletedLocal.isEmpty)
        harness.uploader.postError = nil
        harness.now = harness.now.addingTimeInterval(60)
        harness.center.retry(localAssetIds: [asset.id])
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.count == 2)
        #expect(harness.makeCenter().pending.isEmpty)
    }

    @Test func retryingTheRowSendsEveryFailureAgain() async throws {
        let harness = PostHarness()
        let earlier = harness.now.addingTimeInterval(-3600)
        let ids = ["AbCdEfGhIjKlMnOpQrSt", "ZyXwVuTsRqPoNmLkJiHg"]
        // Two that ran out of retries, as an earlier run left them.
        let stored = ids.map { id in
            QueuedPost(photoId: id, localAssetId: "f00d/\(id).jpg", eventId: harness.event.id,
                       startedAt: postStart, takenAt: earlier, drinkName: nil, drinkIcon: nil,
                       drinkNumber: 1, bac: nil, attempts: 3, nextAttemptAt: earlier, state: .failed)
        }
        try harness.store(PhotoPostQueue(queue: stored))
        harness.relaunch()
        #expect(harness.center.pending.map(\.state) == [.failed, .failed])

        harness.center.retry(localAssetIds: stored.map(\.localAssetId))
        await harness.center.waitUntilIdle()
        // One at a time, 5 s apart: the first goes now, the second once the spacing is up.
        #expect(harness.uploader.posted.map(\.photoId) == [ids[0]])
        #expect(harness.center.pending.count == 1)
        harness.now = harness.now.addingTimeInterval(5)
        harness.center.resume()
        await harness.center.waitUntilIdle()
        #expect(harness.uploader.posted.map(\.photoId) == ids)
        #expect(harness.center.pending.isEmpty)
    }

    // MARK: - Live now heading

    @Test func theRowSaysOutTonightOnlyWhenSomeoneIsLive() {
        #expect(OutTonightCopy.heading(liveCount: 1) == "Out tonight · 1")
        #expect(OutTonightCopy.heading(liveCount: 0) == "Out earlier")
    }

    // MARK: - Stamp glyph and live label

    @Test func stampGlyphIsOneEmojiPerKindOfDrink() {
        #expect(PhotoStamp.glyph(forIcon: "beer-outline") == "🍺")
        #expect(PhotoStamp.glyph(forIcon: "wine") == "🍷")
        #expect(PhotoStamp.glyph(forIcon: "wine-sharp") == "🍷")
        #expect(PhotoStamp.glyph(forIcon: "sparkles") == "🥂")
        #expect(PhotoStamp.glyph(forIcon: "flask-outline") == "🥃")
        #expect(PhotoStamp.glyph(forIcon: "sunny") == "🍹")
        // The app's cocktail icon is a fork and knife; on a photo it is a cocktail.
        #expect(PhotoStamp.glyph(forIcon: "restaurant") == "🍸")
        #expect(PhotoStamp.glyph(forIcon: "something-custom") == "🍸")
    }

    @Test func stampGlyphOnlyOnceADrinkIsLogged() {
        #expect(PhotoStamp(drinkName: nil, drinkIcon: "beer", drinkNumber: 0, bac: nil).glyph == nil)
        #expect(PhotoStamp(drinkName: "Beer", drinkIcon: nil, drinkNumber: 2, bac: nil).glyph == nil)
        #expect(PhotoStamp(drinkName: "Beer", drinkIcon: "beer", drinkNumber: 2, bac: nil).glyph == "🍺")
    }

    // MARK: - Double tap

    @Test func aDoubleTapReactsQuietly() {
        #expect(PhotoDoubleTap.reaction == .beer)
        // Named for what it does, never "Cheers".
        #expect(PhotoDoubleTap.actionName == "React")
        #expect(!PhotoDoubleTap.actionName.localizedCaseInsensitiveContains("cheers"))
        // Each double tap is a new nudge, so the same reaction pulses again.
        let first = ReactionBump(reaction: PhotoDoubleTap.reaction, id: 1)
        let second = ReactionBump(reaction: PhotoDoubleTap.reaction, id: 2)
        #expect(first != second)
    }

    // MARK: - Toast inset

    @Test func aBarAlongTheBottomRaisesTheToast() {
        var insets = ToastInsets()
        // No bar: the toast sits at the bottom as before.
        #expect(insets.bottom == 0)
        insets.raise("night", by: 86)
        #expect(insets.bottom == 86)
        // The tallest bar on screen wins.
        insets.raise("other", by: 50)
        #expect(insets.bottom == 86)
        insets.lower("night")
        #expect(insets.bottom == 50)
        // A height of zero (the screen's tab hidden) withdraws the claim.
        insets.raise("other", by: 0)
        #expect(insets.bottom == 0)
    }

    // MARK: - Toasts

    private let toastStart = Date(timeIntervalSince1970: 1_800_000_000)

    /// Whether `queue` takes its toast down at `seconds` after `toastStart`.
    private func expires(_ queue: inout ToastQueue, at seconds: TimeInterval) -> Bool {
        queue.expire(now: toastStart.addingTimeInterval(seconds))
    }

    @Test func theNewestToastWins() {
        var queue = ToastQueue()
        let first = UUID()
        let second = UUID()
        queue.show(first, duration: 5, now: toastStart)
        queue.show(second, duration: 5, now: toastStart.addingTimeInterval(2))
        #expect(queue.current?.id == second)
        // Taking the old one down leaves the new one up.
        queue.dismiss(first)
        #expect(queue.current?.id == second)
        // It gets its own 5 s, not what was left of the first's.
        let atFirstsEnd = expires(&queue, at: 5)
        #expect(!atFirstsEnd)
        #expect(queue.current?.id == second)
        let atItsEnd = expires(&queue, at: 7)
        #expect(atItsEnd)
        #expect(queue.current == nil)
    }

    @Test func aToastGoesWhenItsTimeIsUp() {
        var queue = ToastQueue()
        let id = UUID()
        queue.show(id, duration: 5, now: toastStart)
        #expect(queue.current?.expiresAt == toastStart.addingTimeInterval(5))
        let early = expires(&queue, at: 4.9)
        #expect(!early)
        #expect(queue.current?.id == id)
        let onTime = expires(&queue, at: 5)
        #expect(onTime)
        #expect(queue.current == nil)
        // Nothing up: nothing to take down.
        let nothing = expires(&queue, at: 60)
        #expect(!nothing)
    }

    @Test func voiceOverFocusHoldsAToast() {
        var queue = ToastQueue()
        let id = UUID()
        queue.show(id, duration: 5, now: toastStart)
        queue.focus(id)
        let whileFocused = expires(&queue, at: 60)
        #expect(!whileFocused)
        #expect(queue.current?.id == id)
        // Focus leaves: its full time again from then.
        queue.unfocus(id, now: toastStart.addingTimeInterval(60))
        let early = expires(&queue, at: 64)
        #expect(!early)
        let onTime = expires(&queue, at: 65)
        #expect(onTime)

        // Focus on a toast already replaced holds nothing.
        let old = UUID()
        let new = UUID()
        queue.show(old, duration: 5, now: toastStart)
        queue.show(new, duration: 5, now: toastStart)
        queue.focus(old)
        let replaced = expires(&queue, at: 5)
        #expect(replaced)
        #expect(queue.current == nil)
    }

    @Test func aCoveredToastWaitsAndGetsItsFullTimeWhenSeen() {
        var queue = ToastQueue()
        let id = UUID()
        queue.show(id, duration: 5, now: toastStart)
        // A notice goes over it for a minute.
        queue.setDrawn(false, now: toastStart.addingTimeInterval(4))
        let whileCovered = expires(&queue, at: 60)
        #expect(!whileCovered)
        // VoiceOver leaving it starts nothing while it is covered.
        queue.unfocus(id, now: toastStart.addingTimeInterval(30))
        #expect(queue.current?.expiresAt == nil)
        queue.setDrawn(true, now: toastStart.addingTimeInterval(60))
        #expect(queue.current?.expiresAt == toastStart.addingTimeInterval(65))
        // Drawn already: its time isn't started again.
        queue.setDrawn(true, now: toastStart.addingTimeInterval(62))
        #expect(queue.current?.expiresAt == toastStart.addingTimeInterval(65))
    }

    @Test func aToastRaisedUnderANoticeWaitsForItToGo() {
        var queue = ToastQueue()
        queue.setDrawn(false, now: toastStart)
        queue.show(UUID(), duration: 5, now: toastStart)
        #expect(queue.current?.expiresAt == nil)
        queue.setDrawn(true, now: toastStart.addingTimeInterval(10))
        #expect(queue.current?.expiresAt == toastStart.addingTimeInterval(15))
    }

    @Test func voiceOverGetsLongerToReachAToast() {
        #expect(ToastQueue.duration(5, voiceOverRunning: false) == 5)
        #expect(ToastQueue.duration(5, voiceOverRunning: true) == 20)
        // A toast asked to stay longer keeps its own time.
        #expect(ToastQueue.duration(30, voiceOverRunning: true) == 30)

        // "Posted" with VoiceOver on: still up after its usual 5 s, gone at 20.
        var queue = ToastQueue()
        queue.show(UUID(), duration: ToastQueue.duration(NightCameraStore.undoSeconds, voiceOverRunning: true),
                   now: toastStart)
        let atUsualEnd = expires(&queue, at: 5)
        #expect(!atUsualEnd)
        let atVoiceOverEnd = expires(&queue, at: 20)
        #expect(atVoiceOverEnd)
    }

    @Test func aToastSaysItsButtonToVoiceOver() {
        #expect(Toast(icon: "checkmark.circle.fill", message: "Posted", action: ToastAction("Undo") {}).spokenText
                == "Posted. Undo is at the bottom of the screen.")
        #expect(Toast(icon: "exclamationmark.circle.fill",
                      message: "Couldn't post this photo. It's saved in your night.").spokenText
                == "Couldn't post this photo. It's saved in your night.")
    }

    // MARK: - Delete copy

    @Test func deleteCopyMatchesThePhoto() {
        #expect(PhotoDeleteCopy.message(isLocal: true, isPending: false)
                == "It's removed for your friends and from your night.")
        #expect(PhotoDeleteCopy.message(isLocal: false, isPending: false) == "It's removed for your friends.")
        #expect(PhotoDeleteCopy.message(isLocal: true, isPending: true)
                == "It won't be posted, and it's removed from your night.")
        #expect(PhotoDeleteCopy.message(isLocal: false, isPending: true)
                == "It won't be posted, and it's removed from your night.")
    }

    @Test func onlyAPostTakenHereIsOnThisPhone() async throws {
        let harness = PostHarness()
        try #require(harness.post() != nil)
        await harness.center.waitUntilIdle()
        let sent = try #require(harness.uploader.posted.first)
        let mine = PhotoPost(
            id: sent.photoId, owner: "me", startedAt: sent.startedAt, takenAt: sent.takenAt,
            mainURL: URL(string: "https://storage.example.com/m.jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: 1, bac: nil
        )
        #expect(harness.center.isOnThisPhone(mine))
        // Taken on my other phone: nothing here links to it.
        let elsewhere = PhotoPost(
            id: "ZyXwVuTsRqPoNmLkJiHg", owner: "me", startedAt: sent.startedAt, takenAt: sent.takenAt,
            mainURL: URL(string: "https://storage.example.com/e.jpg")!, insetURL: nil,
            drinkName: nil, drinkIcon: nil, drinkNumber: 1, bac: nil
        )
        #expect(!harness.center.isOnThisPhone(elsewhere))
    }

    // MARK: - Reports

    @Test func aSecondPhotoOfTheSameFriendIsReportedWhileTheFirstIsOut() async {
        let coordinator = FriendActionCoordinator()
        let friend = FriendProfile(uid: "a", username: "a", photoURL: nil, avatarColor: "#fff")
        let sent = ReportRecorder()
        for postId in ["p1", "p2", "p1"] {
            coordinator.submitReport(friend, key: FriendActionCoordinator.reportKey(uid: "a", postId: postId)) {
                sent.ids.append(postId)
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        // Both photos are out at once; the same photo again while its report is out is not.
        #expect(coordinator.busy == [
            FriendActionCoordinator.reportKey(uid: "a", postId: "p1"),
            FriendActionCoordinator.reportKey(uid: "a", postId: "p2")
        ])
        for _ in 0..<200 where !coordinator.busy.isEmpty {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(sent.ids.sorted() == ["p1", "p2"])
        #expect(coordinator.thanksTarget == friend)
        // A report on the friend themselves is keyed apart from their photos.
        #expect(FriendActionCoordinator.reportKey(uid: "a") == "a")
        #expect(FriendActionCoordinator.reportKey(uid: "a", postId: "p1") != "a")
    }

    @Test func aFailedReportIsKeptForTheDialogsToShowAndThanksNobody() async {
        let coordinator = FriendActionCoordinator()
        let friend = FriendProfile(uid: "a", username: "a", photoURL: nil, avatarColor: "#fff")
        coordinator.submitReport(friend) { throw URLError(.notConnectedToInternet) }
        for _ in 0..<200 where !coordinator.busy.isEmpty {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(coordinator.failure?.title == "Couldn't send report")
        #expect(coordinator.failure?.message == URLError(.notConnectedToInternet).localizedDescription)
        #expect(coordinator.thanksTarget == nil)
    }
}

/// What the reports in a test sent.
@MainActor
private final class ReportRecorder {
    var ids: [String] = []
}

// MARK: - Posting harness

/// Records calls instead of reaching Firebase. `holdPosts` keeps each post call out until
/// `releasePosts()`.
@MainActor
final class FakeUploader: PhotoUploading {
    private(set) var posted: [PostPayload] = []
    /// Deletes that went through.
    private(set) var deleted: [PendingDelete] = []
    private(set) var deleteCalls = 0
    var postError: Error?
    var deleteError: Error?
    /// The post is stored, but its answer can't be read (`postNightPhoto` returns nil).
    var answersUnreadably = false
    var holdPosts = false
    private var held: [CheckedContinuation<Void, Never>] = []
    /// The server stored every post sent, whatever became of its call.
    var keepsPosts = false
    private(set) var storedLookups = 0

    func stored(startedAt: Int64, photoId: String) async throws -> PhotoPost? {
        storedLookups += 1
        guard keepsPosts, let sent = posted.first(where: { $0.photoId == photoId }) else { return nil }
        return PhotoPost(
            id: sent.photoId, owner: "me", startedAt: sent.startedAt, takenAt: sent.takenAt,
            mainURL: URL(string: "https://storage.example.com/stored-\(sent.photoId).jpg")!, insetURL: nil,
            drinkName: sent.drinkName, drinkIcon: sent.drinkIcon, drinkNumber: sent.drinkNumber, bac: sent.bac
        )
    }

    func post(_ payload: PostPayload) async throws -> PhotoPost? {
        posted.append(payload)
        if holdPosts {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                held.append(continuation)
            }
        }
        if let postError { throw postError }
        if answersUnreadably { return nil }
        return PhotoPost(
            id: payload.photoId, owner: "me", startedAt: payload.startedAt, takenAt: payload.takenAt,
            mainURL: URL(string: "https://storage.example.com/\(payload.photoId).jpg")!, insetURL: nil,
            drinkName: payload.drinkName, drinkIcon: payload.drinkIcon,
            drinkNumber: payload.drinkNumber, bac: payload.bac
        )
    }

    func delete(startedAt: Int64, photoId: String) async throws {
        deleteCalls += 1
        if let deleteError { throw deleteError }
        deleted.append(PendingDelete(startedAt: startedAt, photoId: photoId))
    }

    func releasePosts() {
        holdPosts = false
        let waiting = held
        held = []
        waiting.forEach { $0.resume() }
    }
}

/// A center on a temp folder with a fake uploader and a clock that moves only when told.
/// The composite "save" only records ids, so no test touches the real Night Photos folder.
@MainActor
final class PostHarness {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("PhotoPostsTests-\(UUID().uuidString)", isDirectory: true)
    let uploader = FakeUploader()
    var event: NightEvent
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    /// False: the stored queue is there but can't be read, as before the first unlock.
    var queueReadable = true
    /// True: saving the photo to the night fails, as with a full disk.
    var saveFails = false
    /// Whether the account can post, as my profile last answered.
    var identity: PostingIdentity = .username
    /// True: the night is gone from this phone (deleted, or signed out).
    var nightGone = false
    private(set) var savedLocal: [String] = []
    private(set) var deletedLocal: [String] = []
    private(set) var center: PhotoPostCenter!

    var queueFile: URL { folder.appendingPathComponent("queue.json") }
    /// How soon a center looks for a post on the server while its call is out.
    var storedCheck = StoredPostCheck.standard
    let photoCache = PostedPhotoCache()
    /// What the center reported: events, non-fatals and breadcrumbs.
    let monitor = RecordingMonitoring()

    init() {
        let start = Date(timeIntervalSince1970: 1_799_990_000.4567)
        event = NightEvent(
            id: "night-1", userId: "me", name: nil, startTime: start, endTime: nil,
            drivingMode: false, bacLimit: nil, notes: nil, aiReport: nil, createdAt: start
        )
        center = makeCenter()
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A new center on the same folder, as after a relaunch.
    func makeCenter() -> PhotoPostCenter {
        PhotoPostCenter(
            uploader: uploader,
            folder: folder,
            eventLookup: { [weak self] id in
                guard let self, !self.nightGone, self.event.id == id else { return nil }
                return self.event
            },
            identity: { [weak self] in self?.identity ?? .username },
            now: { [weak self] in self?.now ?? Date() },
            saveLocal: { [weak self] _, _, date in
                guard let self, !self.saveFails else { return nil }
                let asset = StoryAsset(id: "f00d/\(SharedNight.ms(date))-\(self.savedLocal.count).jpg",
                                       timestamp: date, isVideo: false)
                self.savedLocal.append(asset.id)
                return asset
            },
            deleteLocal: { [weak self] id in self?.deletedLocal.append(id) },
            readQueue: { [weak self] url in
                guard self?.queueReadable ?? true else { throw CocoaError(.fileReadNoPermission) }
                return try PhotoPostCenter.readQueueFile(at: url)
            },
            storedCheck: storedCheck,
            // Its own, so parallel tests never evict each other's photos.
            photoCache: photoCache,
            monitoring: monitor
        )
    }

    /// Replaces `center` with a new one on the same folder, as after a relaunch.
    @discardableResult
    func relaunch() -> PhotoPostCenter {
        center = makeCenter()
        return center
    }

    /// What is in `queue.json` now.
    func storedQueue() throws -> PhotoPostQueue {
        try JSONDecoder().decode(PhotoPostQueue.self, from: Data(contentsOf: queueFile))
    }

    /// Stores a queue as an earlier run would have, with a main JPEG for each entry.
    func store(_ queue: PhotoPostQueue) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(queue).write(to: queueFile)
        for entry in queue.queue {
            try Data([0xFF, 0xD8, 0xFF]).write(to: folder.appendingPathComponent("\(entry.photoId)-main.jpg"))
        }
    }

    func files() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    @discardableResult
    func post(withFront: Bool = true,
              stamp: PhotoStamp = PhotoStamp(drinkName: "Beer", drinkIcon: "beer-outline", drinkNumber: 1, bac: 0.02)
    ) -> StoryAsset? {
        let photo = Self.image(width: 60, height: 80)
        return center.post(image: photo, main: photo, inset: withFront ? photo : nil, event: event, stamp: stamp)
    }

    func queuedJPEGs() -> [String] {
        files().filter { $0.hasSuffix(".jpg") }
    }

    /// Lets the queue run until it has made `count` post calls (about a second at most).
    func waitForPostCalls(_ count: Int) async {
        for _ in 0..<200 where uploader.posted.count < count {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    static func image(width: CGFloat, height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// Random colour on every pixel, like a dark high-ISO shot only worse. Seeded, so
    /// every run encodes the same bytes.
    static func noise(width: Int, height: Int) -> UIImage? {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for pixel in 0..<(width * height) {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            bytes[pixel * 4] = UInt8(truncatingIfNeeded: state)
            bytes[pixel * 4 + 1] = UInt8(truncatingIfNeeded: state >> 8)
            bytes[pixel * 4 + 2] = UInt8(truncatingIfNeeded: state >> 16)
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(
                  width: width, height: height,
                  bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { return nil }
        return UIImage(cgImage: image, scale: 1, orientation: .up)
    }
}

// MARK: - Toast claims under the night camera

extension PhotoPostsTests {
    @Test func aToastClaimOutlivesItsScreenForAMoment() {
        let left = Date(timeIntervalSince1970: 1_800_000_000)
        var release = ScreenClaimRelease(leftAt: left, grace: ScreenClaimRelease.toastGrace)
        // Just left: the screen may be on its way back, under a closing cover.
        let justLeft = release.isOver(cameraShowing: false, now: left.addingTimeInterval(0.4))
        #expect(!justLeft)
        // It never came back: the claim goes.
        let afterGrace = release.isOver(cameraShowing: false, now: left.addingTimeInterval(ScreenClaimRelease.toastGrace))
        #expect(afterGrace)
    }

    @Test func theNightCameraHoldsTheNightScreensToastClaim() {
        let left = Date(timeIntervalSince1970: 1_800_000_000)
        var release = ScreenClaimRelease(leftAt: left, grace: ScreenClaimRelease.toastGrace)
        // The camera covers the night screen: the claim stays however long it is up.
        let underCamera = release.isOver(cameraShowing: true, now: left.addingTimeInterval(0.2))
        #expect(!underCamera)
        let longUnderCamera = release.isOver(cameraShowing: true, now: left.addingTimeInterval(60))
        #expect(!longUnderCamera)
        // A shot closes it and "Posted · Undo" comes up as it slides away: still above the
        // bar while the night screen comes back.
        let closing = release.isOver(cameraShowing: false, now: left.addingTimeInterval(60.2))
        #expect(!closing)
        let nearlyBack = release.isOver(cameraShowing: false,
                                        now: left.addingTimeInterval(60 + ScreenClaimRelease.toastGrace - 0.1))
        #expect(!nearlyBack)
        // The night screen never came back (the night ended under the camera): it goes.
        let gone = release.isOver(cameraShowing: false, now: left.addingTimeInterval(60 + ScreenClaimRelease.toastGrace))
        #expect(gone)
    }

    // MARK: - Toast window

    @Test func noToastDrawsOverANoticeOrTheUpdateWall() {
        #expect(ToastLayering.draws(noticeUp: false, walled: false))
        // A notice, a safety warning above all, always covers a toast.
        #expect(!ToastLayering.draws(noticeUp: true, walled: false))
        #expect(!ToastLayering.draws(noticeUp: false, walled: true))
        #expect(!ToastLayering.draws(noticeUp: true, walled: true))
    }

    @Test func onlyTheToastsCardTakesTouches() {
        let card = CGRect(x: 16, y: 700, width: 343, height: 52)
        #expect(ToastTouches.taken(at: CGPoint(x: 300, y: 720), card: card, presenting: false))
        // Everywhere else goes through to the app: End Night, a sheet, the camera's shutter.
        #expect(!ToastTouches.taken(at: CGPoint(x: 300, y: 790), card: card, presenting: false))
        #expect(!ToastTouches.taken(at: CGPoint(x: 8, y: 720), card: card, presenting: false))
        // No toast drawn: the window takes nothing.
        #expect(!ToastTouches.taken(at: CGPoint(x: 300, y: 720), card: nil, presenting: false))
        // Something presented from the window itself takes every touch.
        #expect(ToastTouches.taken(at: CGPoint(x: 10, y: 10), card: nil, presenting: true))
    }

    @Test func overASheetOrCoverTheToastTakesNoTouchAndHasNoButton() {
        let card = CGRect(x: 16, y: 700, width: 343, height: 52)
        // The camera reopened over "Posted · Undo", or the Food sheet: a tap on the card's
        // spot is the camera's Swap or a Full meal tile, never Undo.
        #expect(!ToastTouches.taken(at: CGPoint(x: 300, y: 720), card: card, presenting: false,
                                    appPresenting: true))
        // The toast window's own presentation still takes every touch.
        #expect(ToastTouches.taken(at: CGPoint(x: 300, y: 720), card: card, presenting: true,
                                   appPresenting: true))
        // What draws there is the same toast without its button.
        let posted = Toast(icon: "checkmark.circle.fill", message: "Posted", action: ToastAction("Undo") {})
        let bare = posted.withoutAction()
        #expect(bare.id == posted.id)
        #expect(bare.action == nil)
        #expect(bare.message == "Posted")
    }
}

// MARK: - Live now row layout

extension PhotoPostsTests {
    @Test func liveNowColumnsKeepOneWidthWithinTheirBounds() {
        #expect(LiveNowLayout.ringDiameter == 57)
        #expect(LiveNowLayout.columnWidth(scaled: 64) == 64)
        // Growing with the text size, up to the cap.
        #expect(LiveNowLayout.columnWidth(scaled: 75) == 75)
        #expect(LiveNowLayout.columnWidth(scaled: 140) == LiveNowLayout.maxColumnWidth)
        // Never too narrow for the ring, and never thrown by a bad value.
        #expect(LiveNowLayout.columnWidth(scaled: 40) == 64)
        #expect(LiveNowLayout.columnWidth(scaled: .infinity) == 64)
        #expect(LiveNowLayout.columnWidth(scaled: .nan) == 64)
        #expect(LiveNowLayout.maxColumnWidth >= LiveNowLayout.ringDiameter)
    }

    @Test func liveNowFirstRingSitsOnTheFeedsEdge() {
        // A 64 pt column centres the 57 pt ring 3.5 pt in, so the row starts 3.5 pt early.
        #expect(LiveNowLayout.sideInset(columnWidth: 64) == 12.5)
        let firstRing = LiveNowLayout.sideInset(columnWidth: 64) + (64 - LiveNowLayout.ringDiameter) / 2
        #expect(firstRing == LiveNowLayout.margin)
        // At the widest columns too, and never a negative inset.
        let widest = LiveNowLayout.maxColumnWidth
        let widestRing = LiveNowLayout.sideInset(columnWidth: widest) + (widest - LiveNowLayout.ringDiameter) / 2
        #expect(widestRing == LiveNowLayout.margin)
        #expect(LiveNowLayout.sideInset(columnWidth: 200) == 0)
    }

    @Test func fiveLiveNowFriendsFitOnASmallPhoneWithTheSixthPeeking() {
        let column = LiveNowLayout.columnWidth(scaled: LiveNowLayout.baseColumnWidth)
        let step = column + LiveNowLayout.columnSpacing
        let ringInset = (column - LiveNowLayout.ringDiameter) / 2
        let start = LiveNowLayout.sideInset(columnWidth: column)
        let fifthRingEnd = start + 4 * step + ringInset + LiveNowLayout.ringDiameter
        let sixthRingStart = start + 5 * step + ringInset
        #expect(fifthRingEnd <= 375)
        // At least a dozen points of the sixth ring show.
        #expect(sixthRingStart <= 375 - 12)
    }
}

// MARK: - Loading sweep

extension PhotoPostsTests {
    @Test func loadingSweepCrossesOncePerPeriodOnAnyClock() {
        #expect(SkeletonSweep.period == 1.4)
        #expect(SkeletonSweep.phase(at: 0) == 0)
        #expect(abs(SkeletonSweep.phase(at: 0.7) - 0.5) < 1e-9)
        // A whole period on, it starts over.
        #expect(abs(SkeletonSweep.phase(at: 1.4)) < 1e-9)
        #expect(abs(SkeletonSweep.phase(at: 2.1) - 0.5) < 1e-9)
        // Before the clock's start it still runs forward.
        #expect(abs(SkeletonSweep.phase(at: -0.35) - 0.75) < 1e-9)
        // Always within one crossing, today's clock and a hair before zero included.
        for time in [0.01, 1.39, 3.3, -5.6, 786_000_000.3, -1e-20] {
            let phase = SkeletonSweep.phase(at: time)
            #expect(phase >= 0 && phase < 1)
        }
        // A clock that isn't a number is the start.
        #expect(SkeletonSweep.phase(at: .nan) == 0)
        #expect(SkeletonSweep.phase(at: .infinity) == 0)
    }

    @Test func loadingSweepBandStartsOffTheLeftAndEndsOffTheRight() {
        #expect(abs(SkeletonSweep.bandWidth(for: 300) - 180) < 1e-9)
        #expect(SkeletonSweep.bandOffset(phase: 0, width: 300, band: 180) == -180)
        #expect(SkeletonSweep.bandOffset(phase: 0.5, width: 300, band: 180) == 60)
        #expect(SkeletonSweep.bandOffset(phase: 1, width: 300, band: 180) == 300)
        // A phase outside the crossing is held to it.
        #expect(SkeletonSweep.bandOffset(phase: -2, width: 300, band: 180) == -180)
        #expect(SkeletonSweep.bandOffset(phase: 3, width: 300, band: 180) == 300)
        #expect(SkeletonSweep.bandOffset(phase: .nan, width: 300, band: 180) == -180)
        // No band across nothing, or across a width that isn't a number.
        #expect(SkeletonSweep.bandWidth(for: 0) == 0)
        #expect(SkeletonSweep.bandWidth(for: -10) == 0)
        #expect(SkeletonSweep.bandWidth(for: .nan) == 0)
        #expect(SkeletonSweep.bandWidth(for: .infinity) == 0)
    }
}

// MARK: - Big and small photos

extension PhotoPostsTests {
    @Test func theShotPostsWhicheverCameraWasBigAtTheShutter() {
        let backBig = CapturePair.ordered(back: "back", front: "front", frontIsMain: false)
        #expect(backBig.main == "back")
        #expect(backBig.inset == "front")
        let frontBig = CapturePair.ordered(back: "back", front: "front", frontIsMain: true)
        #expect(frontBig.main == "front")
        #expect(frontBig.inset == "back")
        // Without a front photo the back one is big, alone, whatever the live view showed.
        let alone = CapturePair.ordered(back: "back", front: nil, frontIsMain: true)
        #expect(alone.main == "back")
        #expect(alone.inset == nil)
    }

    @Test func aSelfieTakenBigPostsAndSavesBig() throws {
        let back = PostHarness.image(width: 300, height: 400)
        let front = PostHarness.image(width: 90, height: 120)
        let pair = CapturePair.ordered(back: back, front: front, frontIsMain: true)
        let made = CapturedJPEGs.make(main: pair.main, inset: pair.inset, uploads: true)
        // The night's copy is drawn on the selfie, the back photo in its corner.
        #expect(made.composite.size == CGSize(width: 90, height: 120))
        let main = try #require(made.main.flatMap { UIImage(data: $0) })
        let inset = try #require(made.inset.flatMap { UIImage(data: $0) })
        #expect(main.size == CGSize(width: 90, height: 120))
        #expect(inset.size == CGSize(width: 300, height: 400))
    }

    @Test func theSmallPhotoIsSentSharpEnoughToBeSwappedBig() {
        #expect(PostJPEG.insetMaxSide == 1080)
        // Never above what the server takes.
        #expect(PostJPEG.insetMaxBytes <= 512 * 1024)
    }

    @Test func aGrainyNightSelfieStillPostsItsSmallPhoto() throws {
        // Steps down from 1080 px rather than dropping the selfie.
        #expect(PostJPEG.insetSides == [1080, 720, 540])
        // Grain on every pixel, the worst case for JPEG.
        let selfie = try #require(PostHarness.noise(width: 1080, height: 1440))
        let inset = try #require(PostJPEG.insetJPEG(selfie))
        #expect(inset.count <= PostJPEG.insetMaxBytes)
        let size = try #require(UIImage(data: inset)?.size)
        #expect(size.height <= 1080 && size.width < size.height)
    }

    /// What is under the fingers stays under them, as in BeReal.
    @Test func aPinchGrowsThePhotoAboutTheFingersAndCarriesItAlong() {
        let frame = CGSize(width: 300, height: 400)
        let start = CGPoint(x: 100, y: 100)
        let grown = PhotoZoom().moved(by: 2, from: start, to: start, in: frame)
        #expect(grown == PhotoZoom(spread: 2, offset: CGSize(width: -100, height: -100)))
        // Moved without spreading, it goes along.
        let moved = grown.moved(by: 1, from: start, to: CGPoint(x: 60, y: 150), in: frame)
        #expect(moved == PhotoZoom(spread: 2, offset: CGSize(width: -140, height: -50)))
        // Grown again from there, the point under the fingers (100, 100 of the photo) stays.
        let more = moved.moved(by: 1.5, from: CGPoint(x: 60, y: 150), to: CGPoint(x: 60, y: 150), in: frame)
        #expect(more == PhotoZoom(spread: 3, offset: CGSize(width: -240, height: -150)))
    }

    @Test func aPinchedPhotoAlwaysFillsItsFrame() {
        let frame = CGSize(width: 300, height: 400)
        let middle = CGPoint(x: 150, y: 200)
        // Inward it never shrinks, and the fingers trembling there don't grow it.
        let closed = PhotoZoom().moved(by: 0.5, from: middle, to: middle, in: frame)
        #expect(closed.scale == 1 && closed.offset == .zero)
        #expect(closed.moved(by: 1.05, from: middle, to: middle, in: frame).scale == 1)
        // Past the most it stops growing, still about the fingers.
        let most = PhotoZoom().moved(by: 9, from: middle, to: middle, in: frame)
        #expect(most.scale == PhotoZoom.maxScale)
        #expect(most.offset == CGSize(width: -450, height: -600))
        // Pushed far past either edge, it stops at the edge.
        let far = most.moved(by: 1, from: middle, to: CGPoint(x: 5000, y: -5000), in: frame)
        #expect(far.offset == CGSize(width: 0, height: -1200))
        // Closed again near a corner, it is back in its place.
        let shut = far.moved(by: 0.1, from: middle, to: middle, in: frame)
        #expect(shut.scale == 1 && shut.offset == .zero)
    }

    /// Pinched again on its way back, a photo is taken from where it is.
    @Test func aPhotoLetGoOfGoesBackWithoutPassingItsPlace() {
        let letGo = PhotoZoom(spread: 9, offset: CGSize(width: -300, height: 0))
        #expect(letGo.back(after: 0) == PhotoZoom(spread: 4, offset: letGo.offset))
        var last = letGo.scale
        for step in 1...9 {
            let now = letGo.back(after: PhotoZoom.backSeconds * Double(step) / 10)
            #expect(now.scale < last && now.scale >= 1)
            #expect(abs(now.offset.width + (now.scale - 1) * 100) < 0.001)
            last = now.scale
        }
        #expect(letGo.back(after: 60) == PhotoZoom())
    }

    @Test func onlyTheCardThatHoldsTheFeedFreesIt() {
        #expect(PhotoZoom.holder(nil, card: "a", pinched: true) == "a")
        #expect(PhotoZoom.holder("a", card: "b", pinched: false) == "a")
        #expect(PhotoZoom.holder("a", card: "a", pinched: false) == nil)
    }

    @Test func holdingTheBigPhotoHidesTheSmallOneOnlyWhenThereIsOne() {
        #expect(PostWholePhoto.minimumPress == .milliseconds(250))
        #expect(!PostWholePhoto.hidesInset(hasInset: true, held: false, voiceOver: false))
        #expect(PostWholePhoto.hidesInset(hasInset: true, held: true, voiceOver: false))
        #expect(PostWholePhoto.hidesInset(hasInset: true, held: false, voiceOver: true))
        // Pinched, the big photo shows alone too.
        #expect(PostWholePhoto.hidesInset(hasInset: true, held: false, voiceOver: false, pinching: true))
        // A post from one camera has nothing to hide.
        #expect(!PostWholePhoto.hidesInset(hasInset: false, held: true, voiceOver: true, pinching: true))
        // VoiceOver's action says what it does next.
        #expect(PostWholePhoto.actionName(showingWhole: false) == "Show whole photo")
        #expect(PostWholePhoto.actionName(showingWhole: true) == "Show both photos")
    }
}

// MARK: - Fast feed photos

extension PhotoPostsTests {
    /// A post with both photos as posted, and none of the light copies or the preview.
    private var postedPhotosDoc: [String: Any] {
        [
            "taken_at": Int64(1_800_000_123_000),
            "main_url": "https://storage.example.com/main.jpg",
            "inset_url": "https://storage.example.com/inset.jpg"
        ]
    }

    /// A friend's post `id` as the feed lists it.
    private func lightFeedRow(_ id: String) -> PhotoFeedItem {
        let night = feedItem("friend", feedNight(start: feedBase))
        return PhotoFeedItem(profile: night.profile, night: night.night,
                             post: feedPhoto(id, on: night, minutes: 1), isMine: false)
    }

    @Test func theFeedLoadsTheLightCopiesWhenTheServerMadeThem() throws {
        var doc = postedPhotosDoc
        doc["main_feed_url"] = "https://storage.example.com/main_feed.jpg"
        doc["inset_feed_url"] = "https://storage.example.com/inset_feed.jpg"
        doc["preview"] = "AQID"
        let post = try #require(PhotoPost.parse(doc, id: "p", owner: "u", startedAt: postStart))
        let main = try #require(URL(string: "https://storage.example.com/main.jpg"))
        let inset = try #require(URL(string: "https://storage.example.com/inset.jpg"))
        let mainFeed = try #require(URL(string: "https://storage.example.com/main_feed.jpg"))
        let insetFeed = try #require(URL(string: "https://storage.example.com/inset_feed.jpg"))
        #expect(post.feedMain == FeedPhotoSource(url: mainFeed, postedURL: main))
        #expect(post.feedInset == FeedPhotoSource(url: insetFeed, postedURL: inset))
        // Loaded ahead big photo first.
        #expect(post.feedPhotos.map(\.url) == [mainFeed, insetFeed])
        #expect(post.preview == Data([1, 2, 3]))
        // The photos as posted stay what they were.
        #expect(post.mainURL == main)
        #expect(post.insetURL == inset)
    }

    @Test func anOlderPostLoadsItsPhotosAsPosted() throws {
        let post = try #require(PhotoPost.parse(postedPhotosDoc, id: "p", owner: "u", startedAt: postStart))
        #expect(post.mainFeedURL == nil)
        #expect(post.insetFeedURL == nil)
        #expect(post.preview == nil)
        #expect(post.feedMain == FeedPhotoSource(url: post.mainURL, postedURL: post.mainURL))
        let inset = try #require(post.insetURL)
        #expect(post.feedInset == FeedPhotoSource(url: inset, postedURL: inset))
    }

    @Test func aBadLightCopyOnlyDropsItself() throws {
        for bad in [NSNull(), "", "not a url", "http://storage.example.com/feed.jpg", 42] as [Any] {
            var doc = postedPhotosDoc
            doc["main_feed_url"] = bad
            doc["inset_feed_url"] = bad
            doc["preview"] = bad
            let post = try #require(PhotoPost.parse(doc, id: "p", owner: "u", startedAt: postStart))
            #expect(post.feedMain.url == post.mainURL)
            #expect(post.feedInset?.url == post.insetURL)
            #expect(post.preview == nil)
        }
        // A light copy of a small photo the post doesn't have is no small photo.
        var mainOnly = postedPhotosDoc
        mainOnly["inset_url"] = nil
        mainOnly["inset_feed_url"] = "https://storage.example.com/inset_feed.jpg"
        let post = try #require(PhotoPost.parse(mainOnly, id: "p", owner: "u", startedAt: postStart))
        #expect(post.feedInset == nil)
        #expect(post.feedPhotos == [post.feedMain])
    }

    @Test func thePreviewIsReadOnlyAsSmallBase64() {
        #expect(PhotoPost.previewData("AQID") == Data([1, 2, 3]))
        // A data: prefix is read too.
        #expect(PhotoPost.previewData("data:image/jpeg;base64,AQID") == Data([1, 2, 3]))
        for bad in [NSNull(), "", "not base64!", 42, "data:image/jpeg;base64,"] as [Any] {
            #expect(PhotoPost.previewData(bad) == nil)
        }
        #expect(PhotoPost.previewData(nil) == nil)
        // Far too big to be a preview: never decoded.
        let huge = Data(count: PhotoPost.previewMaxCharacters).base64EncodedString()
        #expect(PhotoPost.previewData(huge) == nil)
    }

    @Test func thePreviewIsDrawnBlurredInItsOwnShape() throws {
        // As the server sends it: a JPEG of at most 32 px a side.
        let jpeg = try #require(PostHarness.image(width: 24, height: 32).jpegData(compressionQuality: 0.7))
        let preview = try #require(FeedPhotoLoader.blurredPreview(jpeg)?.cgImage)
        #expect(preview.width == 48)
        #expect(preview.height == FeedPhotoLoader.previewSide)
        #expect(FeedPhotoLoader.blurredPreview(Data("not a jpeg".utf8)) == nil)
    }

    @Test func aPreviewIsDecodedOnceAndJunkIsNeverTriedAgain() throws {
        // Its own loader, not the app's.
        let loader = FeedPhotoLoader()
        let url = try #require(URL(string: "https://storage.example.com/main.jpg"))
        let jpeg = try #require(PostHarness.image(width: 24, height: 32).jpegData(compressionQuality: 0.7))
        let first = try #require(loader.previewImage(jpeg, for: url))
        // From memory the second time.
        #expect(loader.previewImage(jpeg, for: url) === first)
        let other = try #require(URL(string: "https://storage.example.com/other.jpg"))
        #expect(loader.previewImage(Data("junk".utf8), for: other) == nil)
        #expect(loader.previewImage(Data("junk".utf8), for: other) == nil)
    }

    @Test func theBlurAveragesEachPixelWithItsNeighbours() {
        // One row of five opaque pixels, a red one in the middle.
        var row: [UInt8] = []
        for red in [0, 0, 255, 0, 0] as [UInt8] {
            row += [red, 0, 0, 255]
        }
        let blurred = FeedPhotoLoader.boxBlur(row, width: 5, height: 1, radius: 1)
        #expect(stride(from: 0, to: 20, by: 4).map { blurred[$0] } == [0, 85, 85, 85, 0])
        // Still no green, still opaque.
        #expect(stride(from: 1, to: 20, by: 4).allSatisfy { blurred[$0] == 0 })
        #expect(stride(from: 3, to: 20, by: 4).allSatisfy { blurred[$0] == 255 })
        // Flat stays flat; nothing changes without a radius or with the wrong byte count.
        let flat = [UInt8](repeating: 77, count: 3 * 2 * 4)
        #expect(FeedPhotoLoader.boxBlur(flat, width: 3, height: 2, radius: 2) == flat)
        #expect(FeedPhotoLoader.boxBlur(row, width: 5, height: 1, radius: 0) == row)
        #expect(FeedPhotoLoader.boxBlur(row, width: 4, height: 1, radius: 1) == row)
    }

    @Test func aPhotosSizeComesFromItsWidthAlone() throws {
        #expect(FeedPhotoLoader.pixels(forWidth: 390, scale: 3) == CGSize(width: 1170, height: 1560))
        #expect(FeedPhotoLoader.pixels(forWidth: 0, scale: 3) == .zero)
        #expect(FeedPhotoLoader.pixels(forWidth: .nan, scale: 3) == .zero)
        #expect(FeedPhotoLoader.pixels(forWidth: 390, scale: 0) == .zero)
        // The same width, the same key: a card finds what the feed loaded ahead for it.
        let url = try #require(URL(string: "https://storage.example.com/main_feed.jpg"))
        let card = FeedPhotoLoader.pixels(forWidth: 390, scale: 3)
        #expect(FeedPhotoLoader.key(url, pixels: card) == FeedPhotoLoader.key(url, pixels: CGSize(width: 1170, height: 1560)))
        #expect(FeedPhotoLoader.key(url, pixels: card) != FeedPhotoLoader.key(url, pixels: CGSize(width: 1080, height: 1440)))
    }

    @Test func aPhotoIsDecodedJustBigEnoughToFillItsFrame() {
        let frame = FeedPhotoLoader.pixels(forWidth: 361, scale: 3)
        #expect(frame == CGSize(width: 1083, height: 1444))
        // A photo as posted, twice the frame: decoded at the frame.
        #expect(FeedPhotoLoader.decodedLongSide(of: CGSize(width: 2160, height: 2880), filling: frame) == 1444)
        // A light copy smaller than the frame: never blown up.
        #expect(FeedPhotoLoader.decodedLongSide(of: CGSize(width: 810, height: 1080), filling: frame) == 1080)
        // A wide photo fills the tall frame by its height.
        #expect(FeedPhotoLoader.decodedLongSide(of: CGSize(width: 4000, height: 3000), filling: frame) == 1925)
        // Sizes that can't be read: decoded whole.
        #expect(FeedPhotoLoader.decodedLongSide(of: nil, filling: frame) == nil)
        #expect(FeedPhotoLoader.decodedLongSide(of: CGSize(width: 2160, height: 2880), filling: .zero) == nil)
    }

    @Test func aPhotoIsDecodedAtTheSizeItIsDrawn() throws {
        let jpeg = try #require(PostHarness.image(width: 400, height: 300).jpegData(compressionQuality: 0.8))
        // Filling a square, the wide photo keeps its height: about 133 x 100, not 400 x 300.
        let small = try #require(FeedPhotoLoader.decode(jpeg, filling: CGSize(width: 100, height: 100))?.cgImage)
        #expect(max(small.width, small.height) <= 134)
        #expect(min(small.width, small.height) >= 99)
        // A frame bigger than the photo: its own size.
        let whole = try #require(FeedPhotoLoader.decode(jpeg, filling: CGSize(width: 1000, height: 1000))?.cgImage)
        #expect(whole.width == 400)
        #expect(whole.height == 300)
        #expect(FeedPhotoLoader.decode(Data("not a jpeg".utf8), filling: CGSize(width: 100, height: 100)) == nil)
    }

    @Test func theFeedLoadsTheNextFivePostsAheadOfTheOneOnScreen() {
        let rows = (0..<8).map { lightFeedRow("p\($0)") }
        #expect(FeedPhotoPrefetch.posts(after: "p0", in: rows).map(\.id) == ["p1", "p2", "p3", "p4", "p5"])
        // Near the end, what is left.
        #expect(FeedPhotoPrefetch.posts(after: "p5", in: rows).map(\.id) == ["p6", "p7"])
        #expect(FeedPhotoPrefetch.posts(after: "p7", in: rows).isEmpty)
        // A row the feed no longer has loads nothing.
        #expect(FeedPhotoPrefetch.posts(after: "gone", in: rows).isEmpty)
        #expect(FeedPhotoPrefetch.posts(after: "p0", in: rows, count: 0).isEmpty)
        // Back in the app: the newest five.
        #expect(FeedPhotoPrefetch.first(rows).map(\.id) == ["p0", "p1", "p2", "p3", "p4"])
        #expect(FeedPhotoPrefetch.first(Array(rows.prefix(2))).map(\.id) == ["p0", "p1"])
    }
}
