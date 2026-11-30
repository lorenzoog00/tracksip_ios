import Foundation
import UIKit
import Combine

// MARK: - Queue

/// A photo waiting to post. Kept on disk with its two JPEGs until it uploads, is
/// deleted, or can never post.
nonisolated struct QueuedPost: Codable, Equatable, Identifiable {
    nonisolated enum State: String, Codable {
        /// Sent once `nextAttemptAt` comes.
        case waiting
        /// The call is out. Read back from disk as `waiting`: the app died during it.
        case uploading
        /// Given up after its retries ("Couldn't post"); only `retry` sends it again.
        case failed
    }

    var id: String { photoId }
    /// Made once, when the photo is taken (`PhotoPostId`), and reused by every retry.
    var photoId: String
    var localAssetId: String
    var eventId: String
    /// The shared night's `started_at`.
    var startedAt: Int64
    var takenAt: Date
    var drinkName: String?
    var drinkIcon: String?
    var drinkNumber: Int
    var bac: Double?
    /// Calls started, counting one the app died during. Above zero the post may be on
    /// the server even though no answer came back.
    var attempts: Int
    var nextAttemptAt: Date
    var state: State
}

/// A photo on this phone and the post made from it.
nonisolated struct PostLink: Codable, Equatable {
    var localAssetId: String
    var startedAt: Int64
    var photoId: String
}

/// A post to delete on the server, kept until the call goes through.
nonisolated struct PendingDelete: Codable, Equatable {
    var startedAt: Int64
    var photoId: String
}

/// Everything `PhotoPostCenter` keeps, as one JSON file.
nonisolated struct PhotoPostQueue: Codable, Equatable {
    var queue: [QueuedPost] = []
    var links: [PostLink] = []
    var pendingDeletes: [PendingDelete] = []
}

// MARK: - Retries

nonisolated enum PostError: Equatable {
    /// failed-precondition: my shared night isn't on the server yet ("Start a night to post.").
    case notLiveYet
    /// No answer (network), unavailable, resource-exhausted ("Slow down a little."), or
    /// anything else that may pass.
    case transient
    /// invalid-argument, permission-denied, out-of-range (the photo limit, or "This night
    /// is over."): sending it again changes nothing.
    case rejected
}

nonisolated enum PostRetryPolicy {
    /// failed-precondition is retried only this long after the photo was taken.
    static let notLiveYetWindow: TimeInterval = 600
    static let notLiveYetDelays: [TimeInterval] = [15, 30, 60]
    static let transientDelays: [TimeInterval] = [15, 60, 300, 900]
    /// Transient failures stop being retried this long after the photo was taken.
    static let transientGiveUp: TimeInterval = 86_400
    /// A post that never went is dropped (its JPEGs deleted) this long after it was
    /// taken: by then the night is over and the server would refuse it.
    static let forgetAfter: TimeInterval = 172_800

    /// When to send again after `error`, or nil to give up. `attempts` counts the calls
    /// made, the one that just failed included (1 after the first failure).
    static func next(after error: PostError, attempts: Int, takenAt: Date, now: Date) -> Date? {
        switch error {
        case .rejected:
            return nil
        case .notLiveYet:
            guard now < takenAt.addingTimeInterval(notLiveYetWindow) else { return nil }
            return now.addingTimeInterval(delay(notLiveYetDelays, attempts: attempts))
        case .transient:
            guard now < takenAt.addingTimeInterval(transientGiveUp) else { return nil }
            return now.addingTimeInterval(delay(transientDelays, attempts: attempts))
        }
    }

    static func classify(_ error: Error) -> PostError {
        switch status(error) {
        case "FAILED_PRECONDITION":
            return .notLiveYet
        case "OUT_OF_RANGE", "INVALID_ARGUMENT", "PERMISSION_DENIED":
            return .rejected
        default:
            // RESOURCE_EXHAUSTED, UNAVAILABLE, no status at all (network, an undeployed
            // function), and anything else.
            return .transient
        }
    }

    /// A failed delete is kept for another try only after a hiccup. NOT_FOUND means the
    /// post is already gone, and a final error won't change.
    static func retriesDelete(after error: Error) -> Bool {
        status(error) != "NOT_FOUND" && classify(error) == .transient
    }

    /// Waits before the queue wakes to try kept deletes again; the last one repeats.
    static let deleteDelays: [TimeInterval] = [60, 300, 900]

    /// When to try kept deletes again after `failures` hiccups in a row (1 after the first).
    static func nextDelete(failures: Int, now: Date) -> Date {
        now.addingTimeInterval(delay(deleteDelays, attempts: failures))
    }

    static func status(_ error: Error) -> String {
        (error as NSError).userInfo[FirebaseManager.callableStatusKey] as? String ?? ""
    }

    private static func delay(_ delays: [TimeInterval], attempts: Int) -> TimeInterval {
        delays[min(max(attempts, 1), delays.count) - 1]
    }
}

/// What the toast says when a post is turned down for good.
nonisolated enum PhotoRejectionCopy {
    static let generic = "That photo can't be posted."

    /// out-of-range says why in the server's own words ("That's the photo limit for this
    /// night." or "This night is over."); every other final error is the generic line.
    static func title(status: String, serverMessage: String?) -> String {
        guard status == "OUT_OF_RANGE",
              let message = serverMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty
        else { return generic }
        return message
    }

    static func title(for error: Error) -> String {
        title(status: PostRetryPolicy.status(error), serverMessage: (error as NSError).localizedDescription)
    }
}

/// A post the server turned down for good, and what to tell the user about it.
nonisolated struct PostRejection: Equatable {
    var post: QueuedPost
    var title: String
}

// MARK: - Upload

/// Sends posts and deletes them. Tests use a fake, so they never reach Firebase.
@MainActor
protocol PhotoUploading {
    /// Throws only when the post may not be stored. nil: the call went through but its
    /// answer couldn't be read; the post is stored all the same.
    func post(_ payload: PostPayload) async throws -> PhotoPost?
    func delete(startedAt: Int64, photoId: String) async throws
}

/// The callables (`postNightPhoto`, `deleteNightPhoto`).
struct FirebasePhotoUploader: PhotoUploading {
    func post(_ payload: PostPayload) async throws -> PhotoPost? {
        try await FirebaseManager.shared.postNightPhoto(payload)
    }

    func delete(startedAt: Int64, photoId: String) async throws {
        try await FirebaseManager.shared.deleteNightPhoto(startedAt: startedAt, photoId: photoId)
    }
}

/// The upload JPEGs: the back photo is the post, the front one its inset.
nonisolated enum PostJPEG {
    static let mainMaxSide: CGFloat = 1440
    static let mainMaxBytes = 1_500_000
    static let insetMaxSide: CGFloat = 720
    static let insetMaxBytes = 512 * 1024
    private static let qualities: [CGFloat] = [0.8, 0.7, 0.6]

    static func mainJPEG(_ image: UIImage) -> Data? {
        encode(image, maxSide: mainMaxSide, maxBytes: mainMaxBytes)
    }

    static func insetJPEG(_ image: UIImage) -> Data? {
        encode(image, maxSide: insetMaxSide, maxBytes: insetMaxBytes)
    }

    /// Long edge at most `maxSide` pixels, quality 0.8 stepping down to 0.6 to fit
    /// `maxBytes`. nil if it still doesn't fit.
    static func encode(_ image: UIImage, maxSide: CGFloat, maxBytes: Int) -> Data? {
        let sized = resized(image, maxSide: maxSide)
        for quality in qualities {
            if let data = sized.jpegData(compressionQuality: quality), data.count <= maxBytes {
                return data
            }
        }
        return nil
    }

    /// Scaled down (never up) so the long edge is at most `maxSide` pixels.
    static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let longest = max(pixels.width, pixels.height)
        guard longest > maxSide else { return image }
        let factor = maxSide / longest
        let size = CGSize(width: (pixels.width * factor).rounded(), height: (pixels.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// A capture made ready to save and queue, off the main actor: the composite for the
/// night (no bigger than `NightPhotoStore` keeps it) and, unless the night is incognito,
/// the upload JPEGs.
nonisolated struct CapturedJPEGs {
    var composite: UIImage
    /// nil when not uploading, or when the photo can't be made small enough to post.
    var main: Data?
    var inset: Data?

    static func make(back: UIImage, front: UIImage?, uploads: Bool) -> CapturedJPEGs {
        // Shrunk before the front is drawn in, so the composite is one small render.
        let composite = DualCaptureLayout.composite(
            back: PostJPEG.resized(back, maxSide: NightPhotoStore.maxSide),
            front: front
        )
        guard uploads else { return CapturedJPEGs(composite: composite, main: nil, inset: nil) }
        return CapturedJPEGs(
            composite: composite,
            main: PostJPEG.mainJPEG(back),
            inset: front.flatMap { PostJPEG.insetJPEG($0) }
        )
    }
}

/// What became of a shot from a night camera (`PhotoPostCenter.postCapture`).
enum CaptureOutcome {
    /// Saved to the night and queued to post. Undo deletes this photo.
    case queued(StoryAsset)
    /// Saved to the night only: the night is incognito, so it never uploads.
    case savedPrivately
    /// Saved to the night, but it couldn't be queued to post: its upload JPEGs couldn't
    /// be made or written.
    case savedNotQueued
    /// Not even saved to the night.
    case notSaved
}

// MARK: - Center

/// Posting for my nights. `post` saves the photo on the phone and queues the upload;
/// the queue sends one post at a time, at least 5 s apart (the server's limit), and
/// retries by `PostRetryPolicy`. The queue, the JPEGs it will send, and the link from
/// each phone photo to its post live in one folder in Application Support, so a post
/// survives the app being killed and a delete reaches both copies.
///
/// Incognito nights never upload anything; the photo is still saved on the phone.
@MainActor
final class PhotoPostCenter: ObservableObject {
    static let shared = PhotoPostCenter(
        uploader: FirebasePhotoUploader(),
        folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Photo Posts", isDirectory: true),
        eventLookup: { id in AppServices.shared.appState.events.first { $0.id == id } }
    )

    /// The server refuses a post less than 5 s after my previous one.
    static let spacing: TimeInterval = 5

    /// Waiting, uploading and failed posts, oldest first.
    @Published private(set) var pending: [QueuedPost] = []
    /// The last post given up as `.rejected`. The UI says its `title` ("That photo can't be
    /// posted.", or the server's reason) once and sets it back to nil.
    @Published var lastRejection: PostRejection?

    private let uploader: any PhotoUploading
    private let folder: URL
    /// The night a queued photo belongs to. nil: deleted on this phone, or signed out
    /// (which clears the nights).
    private let eventLookup: @MainActor (String) -> NightEvent?
    private let now: @MainActor () -> Date
    private let saveLocal: @MainActor (UIImage, String, Date) -> StoryAsset?
    private let deleteLocal: @MainActor (String) -> Void
    private let readQueue: @MainActor (URL) throws -> Data?

    private var links: [PostLink] = []
    private var pendingDeletes: [PendingDelete] = []

    private var drainTask: Task<Void, Never>?
    private var wakeTask: Task<Void, Never>?
    /// When the queue wakes next, if it will. For tests.
    private(set) var nextWakeAt: Date?
    /// When my last post call ended, for `spacing`.
    private var lastCallAt: Date?
    /// The post whose call is out, and deletes waiting for it to come back.
    private var inFlightPhotoId: String?
    private var inFlightWaiters: [CheckedContinuation<Void, Never>] = []
    private var deletesInFlight: Set<String> = []
    /// Kept deletes: hiccups in a row, and when the queue wakes to try them again.
    private var deleteFailures = 0
    private var nextDeleteAt: Date?
    /// The stored queue is there but can't be read yet (data protection before the first
    /// unlock). Nothing is saved over it and nothing is sent until `resume()` reads it.
    private var queueUnreadable = false
    private var folderReady = false

    /// Readable once the phone has been unlocked after a restart, so a drain that runs on
    /// after the screen locks can still read and write. The JPEGs only wait here until
    /// they upload; the photo itself stays in `NightPhotoStore` (complete protection).
    private static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    init(
        uploader: any PhotoUploading,
        folder: URL,
        eventLookup: @escaping @MainActor (String) -> NightEvent?,
        now: @escaping @MainActor () -> Date = { Date() },
        saveLocal: @escaping @MainActor (UIImage, String, Date) -> StoryAsset? = { image, eventId, date in
            NightPhotoStore.save(image, eventId: eventId, takenAt: date)
        },
        deleteLocal: @escaping @MainActor (String) -> Void = { NightPhotoStore.delete(id: $0) },
        readQueue: @escaping @MainActor (URL) throws -> Data? = { try PhotoPostCenter.readQueueFile(at: $0) }
    ) {
        self.uploader = uploader
        self.folder = folder
        self.eventLookup = eventLookup
        self.now = now
        self.saveLocal = saveLocal
        self.deleteLocal = deleteLocal
        self.readQueue = readQueue
        load()
    }

    /// The stored queue's bytes, or nil when nothing is stored yet. Throws when the file is
    /// there but can't be read (data protection before the first unlock).
    nonisolated static func readQueueFile(at url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    // MARK: Posting

    /// Saves `composite` to the night on this phone and queues `back` (the post) and
    /// `front` (its inset) to post with `stamp`. Returns the saved photo, which `delete`
    /// (and Undo) take. nil when nothing was queued: an incognito night (the photo is
    /// still saved on the phone, and never uploaded), or the photo couldn't be saved.
    @discardableResult
    func post(image composite: UIImage, back: UIImage, front: UIImage?, event: NightEvent, stamp: PhotoStamp) -> StoryAsset? {
        let takenAt = now()
        guard let asset = saveLocal(composite, event.id, takenAt),
              !event.isIncognito,
              let main = PostJPEG.mainJPEG(back)
        else { return nil }
        let inset = front.flatMap { PostJPEG.insetJPEG($0) }
        return enqueue(asset: asset, main: main, inset: inset, event: event, stamp: stamp, takenAt: takenAt)
    }

    /// The cameras' way in: `post`, with the composite and the upload JPEGs made off the
    /// main actor first, so the camera closes without a hitch. The composite comes back
    /// no bigger than the night's own copy, so saving it is one quick encode. Taken at the
    /// moment this is called. Says what became of the shot, so the camera can say so too.
    func postCapture(back: UIImage, front: UIImage?, event: NightEvent, stamp: PhotoStamp) async -> CaptureOutcome {
        let takenAt = now()
        let uploads = !event.isIncognito
        let made = await Task.detached(priority: .userInitiated) {
            CapturedJPEGs.make(back: back, front: front, uploads: uploads)
        }.value
        guard let asset = saveLocal(made.composite, event.id, takenAt) else { return .notSaved }
        guard uploads else { return .savedPrivately }
        guard let main = made.main,
              let queued = enqueue(asset: asset, main: main, inset: made.inset, event: event, stamp: stamp,
                                   takenAt: takenAt)
        else { return .savedNotQueued }
        return .queued(queued)
    }

    /// Whether `post`, one of mine, was taken on this phone: it is linked to its photo in
    /// the night here, which deleting the post removes too (`deletePost`).
    func isOnThisPhone(_ post: PhotoPost) -> Bool {
        links.contains { $0.photoId == post.id && $0.startedAt == post.startedAt }
    }

    /// Writes the upload JPEGs and queues the post. Returns `asset`, or nil when the JPEGs
    /// couldn't be written (the photo stays on the phone).
    private func enqueue(asset: StoryAsset, main: Data, inset: Data?, event: NightEvent, stamp: PhotoStamp,
                         takenAt: Date) -> StoryAsset? {
        let photoId = PhotoPostId.make()
        do {
            try prepareFolder()
            try main.write(to: mainFile(photoId), options: Self.writeOptions)
            if let inset {
                try inset.write(to: insetFile(photoId), options: Self.writeOptions)
            }
        } catch {
            NSLog("Could not queue night photo: %@", error.localizedDescription)
            removeFiles(photoId: photoId)
            return nil
        }

        // Exactly the shared night's `started_at`: SharedNight.build starts the night at
        // event.startTime and writes it through SharedNight.ms.
        let startedAt = SharedNight.ms(event.startTime)
        // Within the server's limits, or every retry of it would be refused.
        let sent = stamp.clampedToServerLimits()
        pending.append(QueuedPost(
            photoId: photoId,
            localAssetId: asset.id,
            eventId: event.id,
            startedAt: startedAt,
            takenAt: takenAt,
            drinkName: sent.drinkName,
            drinkIcon: sent.drinkIcon,
            drinkNumber: sent.drinkNumber,
            bac: sent.bac,
            attempts: 0,
            nextAttemptAt: takenAt,
            state: .waiting
        ))
        links.append(PostLink(localAssetId: asset.id, startedAt: startedAt, photoId: photoId))
        save()
        resume()
        return asset
    }

    /// "Retry" on a post that couldn't post: due again now.
    func retry(_ localAssetId: String) {
        guard let i = pending.firstIndex(where: { $0.localAssetId == localAssetId && $0.state == .failed })
        else { return }
        pending[i].state = .waiting
        pending[i].nextAttemptAt = now()
        save()
        resume()
    }

    /// My own night's posts as Firestore delivers them. A queued or failed entry already
    /// among them did post (its answer was lost, then a retry was refused), so it goes.
    func reconcile(with posts: [PhotoPost]) {
        let posted = Set(posts.map(\.id))
        let done = pending.filter { posted.contains($0.photoId) }
        guard !done.isEmpty else { return }
        done.forEach { removeEntry(photoId: $0.photoId) }
        save()
    }

    // MARK: Deleting

    /// Deletes the photo on this phone and, if it posted or may have, the post. A post
    /// still uploading is waited for, then deleted by the same photoId (the server's
    /// delete is idempotent). A photo that was never sent just leaves the queue.
    func delete(localAssetId: String) async {
        deleteLocal(localAssetId)
        let link = links.first { $0.localAssetId == localAssetId }
        var target = link.map { PendingDelete(startedAt: $0.startedAt, photoId: $0.photoId) }
        var mayBeOnServer = link != nil
        var uploading = false
        if let entry = pending.first(where: { $0.localAssetId == localAssetId }) {
            target = PendingDelete(startedAt: entry.startedAt, photoId: entry.photoId)
            removeEntry(photoId: entry.photoId)
            uploading = inFlightPhotoId == entry.photoId
            // Never sent: there is nothing on the server.
            mayBeOnServer = uploading || entry.attempts > 0
        }
        links.removeAll { $0.localAssetId == localAssetId }
        guard let deletion = target, mayBeOnServer else {
            save()
            return
        }
        // On disk before any wait: if the app dies while the call is out, the next launch
        // still deletes the post.
        queueDelete(deletion)
        save()
        if uploading { await waitForUpload(of: deletion.photoId) }
        await sendDelete(deletion)
    }

    /// Deletes one of my posts from the feed, and its photo on this phone when it is here.
    func deletePost(_ post: PhotoPost) async {
        if let link = links.first(where: { $0.photoId == post.id && $0.startedAt == post.startedAt }) {
            await delete(localAssetId: link.localAssetId)
            return
        }
        // Taken on another phone, or its photo here is already gone: only the post.
        let target = PendingDelete(startedAt: post.startedAt, photoId: post.id)
        queueDelete(target)
        save()
        await sendDelete(target)
    }

    // MARK: Signing out

    /// Sign-out: every queued post, link and kept delete goes, with their JPEGs and the
    /// stored queue, so nothing of this account is ever sent under the next one. A call
    /// already out finishes on its own and finds nothing left to update.
    func signOut() {
        wakeTask?.cancel()
        wakeTask = nil
        nextWakeAt = nil
        pending = []
        links = []
        pendingDeletes = []
        deleteFailures = 0
        nextDeleteAt = nil
        lastRejection = nil
        try? FileManager.default.removeItem(at: folder)
        folderReady = false
        // Nothing stored is left to wait for.
        queueUnreadable = false
    }

    // MARK: Draining

    /// Sends what is due, then sleeps until the next entry is. Safe to call any time
    /// (launch, foreground, after each photo): only one drain runs, and a running drain
    /// picks up new entries itself.
    func resume() {
        if queueUnreadable { load() }
        // Until the stored queue can be read, nothing runs without what it holds.
        guard !queueUnreadable, drainTask == nil else { return }
        drainTask = Task { [weak self] in
            await self?.drain()
        }
    }

    /// Returns once no drain is running. For tests.
    func waitUntilIdle() async {
        while let task = drainTask {
            await task.value
        }
    }

    private func drain() async {
        defer { drainTask = nil }
        var triedDeletes: Set<String> = []
        sweep()
        triedDeletes = await sendPendingDeletes(except: triedDeletes)
        while true {
            sweep()
            guard let entry = nextDue() else { break }
            await upload(entry)
        }
        // Deletes the sweeps queued while posts were going out.
        _ = await sendPendingDeletes(except: triedDeletes)
        scheduleWake()
    }

    /// Drops entries that must never post: their night is gone from this phone (deleted,
    /// or signed out) or turned incognito. Entries that never went are forgotten after
    /// `forgetAfter`.
    private func sweep() {
        let t = now()
        var changed = false
        for entry in pending where entry.state != .uploading {
            if let event = eventLookup(entry.eventId), !event.isIncognito {
                guard t >= entry.takenAt.addingTimeInterval(PostRetryPolicy.forgetAfter) else { continue }
                // The link stays: if an earlier call did land, deleting the photo deletes it.
                removeEntry(photoId: entry.photoId)
            } else {
                removeEntry(photoId: entry.photoId)
                links.removeAll { $0.photoId == entry.photoId }
                // An earlier call may have landed with its answer lost.
                if entry.attempts > 0 {
                    queueDelete(PendingDelete(startedAt: entry.startedAt, photoId: entry.photoId))
                }
            }
            changed = true
        }
        if changed { save() }
    }

    /// The first waiting entry that is due, in queue order, once `spacing` has passed.
    private func nextDue() -> QueuedPost? {
        let t = now()
        if let lastCallAt, t < lastCallAt.addingTimeInterval(Self.spacing) { return nil }
        return pending.first { $0.state == .waiting && $0.nextAttemptAt <= t }
    }

    private func upload(_ entry: QueuedPost) async {
        let mainURL = mainFile(entry.photoId)
        guard let main = try? Data(contentsOf: mainURL) else {
            if FileManager.default.fileExists(atPath: mainURL.path), let i = index(of: entry.photoId) {
                // There but unreadable for now (before the first unlock): later.
                pending[i].nextAttemptAt = now().addingTimeInterval(60)
            } else {
                // Its JPEG is gone, so it can never post.
                removeEntry(photoId: entry.photoId)
            }
            save()
            return
        }
        let payload = PostPayload(
            photoId: entry.photoId,
            startedAt: entry.startedAt,
            takenAt: entry.takenAt,
            mainJpeg: main,
            insetJpeg: try? Data(contentsOf: insetFile(entry.photoId)),
            drinkName: entry.drinkName,
            drinkIcon: entry.drinkIcon,
            drinkNumber: entry.drinkNumber,
            bac: entry.bac
        )
        guard let start = index(of: entry.photoId) else { return }
        pending[start].state = .uploading
        pending[start].attempts += 1
        save()

        inFlightPhotoId = entry.photoId
        var callError: Error?
        do {
            _ = try await uploader.post(payload)
        } catch {
            callError = error
        }
        inFlightPhotoId = nil
        lastCallAt = now()
        let waiters = inFlightWaiters
        inFlightWaiters = []
        waiters.forEach { $0.resume() }

        // Deleted, or seen posted, while the call was out: nothing left to do here.
        guard let i = index(of: entry.photoId) else { return }
        guard let failure = callError else {
            removeEntry(photoId: entry.photoId)
            save()
            return
        }
        let kind = PostRetryPolicy.classify(failure)
        let current = pending[i]
        if let next = PostRetryPolicy.next(after: kind, attempts: current.attempts,
                                          takenAt: current.takenAt, now: now()) {
            pending[i].state = .waiting
            pending[i].nextAttemptAt = next
        } else if kind == .rejected {
            removeEntry(photoId: entry.photoId)
            lastRejection = PostRejection(post: current, title: PhotoRejectionCopy.title(for: failure))
        } else {
            pending[i].state = .failed
        }
        save()
    }

    /// Wakes the queue when its next waiting entry is due, or when kept deletes are to be
    /// tried again, whichever comes first.
    private func scheduleWake() {
        wakeTask?.cancel()
        wakeTask = nil
        nextWakeAt = nil
        var candidates: [Date] = []
        if var postDue = pending.filter({ $0.state == .waiting }).map(\.nextAttemptAt).min() {
            if let lastCallAt { postDue = max(postDue, lastCallAt.addingTimeInterval(Self.spacing)) }
            candidates.append(postDue)
        }
        // A delete whose call is out reschedules for itself if it fails.
        if pendingDeletes.contains(where: { !deletesInFlight.contains($0.photoId) }) {
            candidates.append(nextDeleteAt ?? now())
        }
        guard let due = candidates.min() else { return }
        nextWakeAt = due
        let delay = max(due.timeIntervalSince(now()), 0.5)
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.resume()
        }
    }

    private func waitForUpload(of photoId: String) async {
        guard inFlightPhotoId == photoId else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            inFlightWaiters.append(continuation)
        }
    }

    /// Sends each pending delete not in `tried`; returns `tried` with them added.
    private func sendPendingDeletes(except tried: Set<String>) async -> Set<String> {
        var tried = tried
        for target in pendingDeletes where !tried.contains(target.photoId) {
            tried.insert(target.photoId)
            await sendDelete(target)
        }
        return tried
    }

    /// Sends one kept delete, unless it is already done or already being sent.
    private func sendDelete(_ target: PendingDelete) async {
        guard pendingDeletes.contains(target), deletesInFlight.insert(target.photoId).inserted else { return }
        var kept = false
        do {
            try await uploader.delete(startedAt: target.startedAt, photoId: target.photoId)
            pendingDeletes.removeAll { $0 == target }
            deleteFailures = 0
        } catch {
            if PostRetryPolicy.retriesDelete(after: error) {
                // A hiccup: kept, and the queue wakes to try again.
                kept = true
                deleteFailures += 1
                nextDeleteAt = PostRetryPolicy.nextDelete(failures: deleteFailures, now: now())
            } else {
                // Anything else will never succeed.
                pendingDeletes.removeAll { $0 == target }
            }
        }
        deletesInFlight.remove(target.photoId)
        if pendingDeletes.isEmpty { nextDeleteAt = nil }
        save()
        // A running drain schedules the wake when it ends.
        if kept, drainTask == nil { scheduleWake() }
    }

    private func queueDelete(_ target: PendingDelete) {
        if !pendingDeletes.contains(target) { pendingDeletes.append(target) }
    }

    private func index(of photoId: String) -> Int? {
        pending.firstIndex { $0.photoId == photoId }
    }

    /// Takes the entry out of the queue and deletes its JPEGs.
    private func removeEntry(photoId: String) {
        pending.removeAll { $0.photoId == photoId }
        removeFiles(photoId: photoId)
    }

    // MARK: Files

    private var queueFile: URL { folder.appendingPathComponent("queue.json") }

    private func mainFile(_ photoId: String) -> URL {
        folder.appendingPathComponent("\(photoId)-main.jpg")
    }

    private func insetFile(_ photoId: String) -> URL {
        folder.appendingPathComponent("\(photoId)-inset.jpg")
    }

    private func removeFiles(photoId: String) {
        try? FileManager.default.removeItem(at: mainFile(photoId))
        try? FileManager.default.removeItem(at: insetFile(photoId))
    }

    private func prepareFolder() throws {
        guard !folderReady else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = folder
        try? url.setResourceValues(values)
        folderReady = true
    }

    /// Reads the stored queue. A file that is there but can't be read leaves
    /// `queueUnreadable` set, so nothing is saved over it and `resume()` tries again. A
    /// file that reads but won't decode is moved aside, and the queue starts empty.
    private func load() {
        let read: Data?
        do {
            read = try readQueue(queueFile)
        } catch {
            queueUnreadable = true
            NSLog("The photo post queue can't be read yet: %@", error.localizedDescription)
            return
        }
        let wasUnreadable = queueUnreadable
        queueUnreadable = false
        guard let data = read else { return }

        let stored: PhotoPostQueue
        do {
            stored = try JSONDecoder().decode(PhotoPostQueue.self, from: data)
        } catch {
            NSLog("The photo post queue is corrupt, moving it aside: %@", error.localizedDescription)
            let aside = folder.appendingPathComponent("queue-unreadable-\(SharedNight.ms(now())).json")
            do {
                try FileManager.default.moveItem(at: queueFile, to: aside)
            } catch {
                // Still in the way: never save over it; the next resume tries again.
                queueUnreadable = true
            }
            return
        }

        // What this run did before the queue could be read (nothing, at launch) goes after it.
        let storedIds = Set(stored.queue.map(\.photoId))
        let added = pending.filter { !storedIds.contains($0.photoId) }
        // A call that was out when the app died is due again.
        let restored = stored.queue.map { entry -> QueuedPost in
            var entry = entry
            if entry.state == .uploading { entry.state = .waiting }
            return entry
        }
        pending = restored + added
        links = stored.links + links.filter { !stored.links.contains($0) }
        pendingDeletes = stored.pendingDeletes + pendingDeletes.filter { !stored.pendingDeletes.contains($0) }
        if wasUnreadable { save() }
    }

    private func save() {
        guard !queueUnreadable else { return }
        let stored = PhotoPostQueue(queue: pending, links: links, pendingDeletes: pendingDeletes)
        do {
            try prepareFolder()
            try JSONEncoder().encode(stored).write(to: queueFile, options: Self.writeOptions)
        } catch {
            NSLog("Could not save the photo post queue: %@", error.localizedDescription)
        }
    }
}
