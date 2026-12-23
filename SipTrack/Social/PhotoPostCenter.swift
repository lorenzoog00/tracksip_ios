import Foundation
import UIKit
import Combine
import Network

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
    /// When the server first answered failed-precondition (my shared night not on the
    /// server yet). Its 10-minute window counts from here, not from `takenAt`, so a photo
    /// taken offline long ago still gets its window once the phone is back online. nil
    /// until then, and in queues stored before it existed.
    var notLiveYetSince: Date? = nil
}

/// My own posts' photos as this phone uploaded them, under the URLs the server gave them:
/// the posted card draws them at once (`PostPhotoImage`), so the photo just taken goes from
/// blurred to sharp instead of through a load of what was just sent. Memory only.
nonisolated final class PostedPhotoCache: @unchecked Sendable {
    static let shared = PostedPhotoCache()
    private let cache = NSCache<NSURL, UIImage>()

    init() {
        // A drawn main photo is about 11 MB: the last few posts are all it needs, since
        // after a relaunch they load by URL anyway.
        cache.countLimit = 8
    }

    func store(_ jpeg: Data?, for url: URL?) {
        guard let jpeg, let url, let image = UIImage(data: jpeg) else { return }
        cache.setObject(image, forKey: url as NSURL)
    }

    func image(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }
}

/// A post the server has just confirmed: the "Posted · Undo" toast's (`PhotoPostCenter.didPost`).
nonisolated struct PostedNotice: Equatable {
    let photoId: String
    let localAssetId: String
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
    /// "Pick a username first.": this account has no username, so nothing of it can post.
    /// Final, and dropped without a word: the photo was never meant to post.
    case noUsername
}

/// Whether this account can post at all. Posts need a username: without one no shared
/// night is written, and the server turns every post down.
nonisolated enum PostingIdentity: Equatable {
    /// My profile hasn't answered yet (a cold start: the lock-screen camera usually
    /// launches the app before it arrives). Photos may post: they are queued and sent as
    /// usual, and if there turns out to be no username the server answers "Pick a username
    /// first.", which drops the post without a word.
    case unknown
    /// No username: nothing posts. A shot is kept on the phone like an incognito one, and
    /// anything still queued is dropped, its photo kept on the phone, so it never posts
    /// later once a username is picked.
    case noUsername
    case username

    /// Anything but a profile known to have no username.
    var mayPost: Bool { self != .noUsername }

    /// Whether a photo taken now would post: I'm out on a night that isn't incognito, and I may post.
    func canPost(during night: NightEvent?) -> Bool {
        guard let night, !night.isIncognito else { return false }
        return mayPost
    }
}

/// "Add photo" on the camera buttons for a while after a drink: the Live Activity's and
/// the tab bar's. Only where the photo would post (the night running, not incognito, a
/// username or a profile not loaded yet), and gone once a photo is taken on that night.
/// It only points at the camera: no card, sound or haptic, and nothing about drinking.
nonisolated struct PhotoNudge: Equatable {
    let eventId: String
    let until: Date

    static let duration: TimeInterval = 10 * 60

    /// After a drink on `eventId`'s night, or nil where a photo wouldn't post.
    static func after(drinkOn eventId: String, activeEventId: String?, incognito: Bool,
                      identity: PostingIdentity, now: Date) -> PhotoNudge? {
        guard eventId == activeEventId, !incognito, identity.mayPost else { return nil }
        return PhotoNudge(eventId: eventId, until: now.addingTimeInterval(duration))
    }

    func shows(on eventId: String?, at now: Date) -> Bool {
        eventId == self.eventId && now < until
    }
}

nonisolated enum PostRetryPolicy {
    /// failed-precondition is retried only this long after the server first answered it
    /// (`QueuedPost.notLiveYetSince`), or after the photo was taken when that isn't known.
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
    /// `notLiveYetSince` is when the server first answered failed-precondition; the
    /// failed-precondition window counts from then (from `takenAt` when nil).
    static func next(after error: PostError, attempts: Int, takenAt: Date,
                     notLiveYetSince: Date? = nil, now: Date) -> Date? {
        switch error {
        case .rejected, .noUsername:
            return nil
        case .notLiveYet:
            let windowStart = max(takenAt, notLiveYetSince ?? takenAt)
            guard now < windowStart.addingTimeInterval(notLiveYetWindow) else { return nil }
            return now.addingTimeInterval(delay(notLiveYetDelays, attempts: attempts))
        case .transient:
            guard now < takenAt.addingTimeInterval(transientGiveUp) else { return nil }
            return now.addingTimeInterval(delay(transientDelays, attempts: attempts))
        }
    }

    static func classify(_ error: Error) -> PostError {
        let code = status(error)
        if isNoUsername(status: code, serverMessage: (error as NSError).localizedDescription) {
            return .noUsername
        }
        switch code {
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

    /// The server's "Pick a username first.": permission-denied now, failed-precondition
    /// from the backend before it.
    static func isNoUsername(status: String, serverMessage: String?) -> Bool {
        guard status == "PERMISSION_DENIED" || status == "FAILED_PRECONDITION",
              let message = serverMessage?.lowercased()
        else { return false }
        return message.contains("pick a username")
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
    static let generic = String(localized: "That photo can't be posted.")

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
    /// My post as the server stored it, or nil while it isn't there: how the queue finds
    /// out a post went through when its answer is late, lost or unreadable.
    func stored(startedAt: Int64, photoId: String) async throws -> PhotoPost?
}

/// When the queue looks for a post on the server itself while its call is out: a post
/// lands in 1 to 5 s, and a reply that never comes must not leave "Posting…" up.
nonisolated struct StoredPostCheck: Equatable {
    var after: Duration
    var every: Duration

    static let standard = StoredPostCheck(after: .seconds(4), every: .seconds(3))
}

/// The callables (`postNightPhoto`, `deleteNightPhoto`).
struct FirebasePhotoUploader: PhotoUploading {
    func post(_ payload: PostPayload) async throws -> PhotoPost? {
        try await FirebaseManager.shared.postNightPhoto(payload)
    }

    func delete(startedAt: Int64, photoId: String) async throws {
        try await FirebaseManager.shared.deleteNightPhoto(startedAt: startedAt, photoId: photoId)
    }

    func stored(startedAt: Int64, photoId: String) async throws -> PhotoPost? {
        try await FirebaseManager.shared.storedNightPhoto(startedAt: startedAt, photoId: photoId)
    }
}

/// The upload JPEGs: `main` is the big photo as posted, `inset` the small one. Either
/// camera can be either: the one big in the camera when the shutter fired is `main`
/// (`CapturePair`).
nonisolated enum PostJPEG {
    static let mainMaxSide: CGFloat = 1440
    /// The server's `MAIN_MAX_BYTES`.
    static let mainMaxBytes = 1_500_000
    /// Big enough that the small photo stays sharp when a viewer swaps it big in the feed.
    static let insetMaxSide: CGFloat = 1080
    /// The server's `INSET_MAX_BYTES`.
    static let insetMaxBytes = 512 * 1024
    /// Long edges tried for the small photo, biggest first. A dark, grainy night selfie
    /// can miss `insetMaxBytes` at 1080 px even at quality 0.6, and a smaller selfie
    /// beats a post that silently goes up without it.
    static let insetSides: [CGFloat] = [insetMaxSide, 720, 540]
    private static let qualities: [CGFloat] = [0.8, 0.7, 0.6]

    static func mainJPEG(_ image: UIImage) -> Data? {
        encode(image, maxSide: mainMaxSide, maxBytes: mainMaxBytes)
    }

    static func insetJPEG(_ image: UIImage) -> Data? {
        for side in insetSides {
            if let data = encode(image, maxSide: side, maxBytes: insetMaxBytes) {
                return data
            }
        }
        return nil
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
/// the upload JPEGs. Both keep the shot's arrangement: `main` big, `inset` small.
nonisolated struct CapturedJPEGs {
    var composite: UIImage
    /// nil when not uploading, or when the photo can't be made small enough to post.
    var main: Data?
    var inset: Data?
    /// The big and small photos kept apart on the phone (`NightPhotoStore.saveParts`).
    var parts: (main: Data, inset: Data)? = nil

    static func make(main: UIImage, inset: UIImage?, uploads: Bool) -> CapturedJPEGs {
        // Shrunk before the small photo is drawn in, so the composite is one small render.
        let composite = DualCaptureLayout.composite(
            main: PostJPEG.resized(main, maxSide: NightPhotoStore.maxSide),
            inset: inset
        )
        let parts = NightPhotoStore.partJPEGs(main: main, inset: inset)
        guard uploads else { return CapturedJPEGs(composite: composite, main: nil, inset: nil, parts: parts) }
        return CapturedJPEGs(
            composite: composite,
            main: PostJPEG.mainJPEG(main),
            inset: inset.flatMap { PostJPEG.insetJPEG($0) },
            parts: parts
        )
    }
}

/// What became of a shot from a night camera (`PhotoPostCenter.postCapture`).
enum CaptureOutcome {
    /// Saved to the night and queued to post. Undo deletes this photo.
    case queued(StoryAsset)
    /// Saved to the night only: the night is incognito, or this account is known to have no
    /// username, so it never uploads.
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
    static let shared: PhotoPostCenter = {
        let center = PhotoPostCenter(
            uploader: FirebasePhotoUploader(),
            folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Photo Posts", isDirectory: true),
            eventLookup: { id in AppContainer.shared.app.nightStore.events.first { $0.id == id } },
            identity: { AppContainer.shared.friends.postingIdentity }
        )
        // Only the app's own center: test centers never watch the network.
        center.watchConnectivity()
        return center
    }()

    /// The server refuses a post less than 5 s after my previous one.
    static let spacing: TimeInterval = 5

    /// Waiting, uploading and failed posts, oldest first.
    @Published private(set) var pending: [QueuedPost] = []
    /// Posts the server has confirmed, as its answer described them, until my night's
    /// listener brings them. The feed shows them as posted cards meanwhile, so a post is
    /// never "Posting…" once it has posted, however long the listener takes. Each goes when
    /// `reconcile` sees it, or it is deleted; never stored (after a relaunch the listener
    /// has it).
    @Published private(set) var confirmed: [PhotoPost] = []
    /// Posts that went through, as they last stood in the queue. Each stands in as a
    /// "Posted" card until the feed shows the post itself (from `confirmed`, or once my
    /// night's listener brings it; the feed decides from what it shows), so a posted photo
    /// is never on no card, even while its night isn't listed yet. Each goes when
    /// `reconcile` sees it posted, it is deleted, or its night goes; never stored.
    @Published private(set) var awaitingFeed: [QueuedPost] = []
    /// Each post taken since the app opened, as the server confirms it: the "Posted · Undo"
    /// toast.
    let didPost = PassthroughSubject<PostedNotice, Never>()
    /// The phone has no network: a post waiting to go says "Waiting for network".
    @Published private(set) var isOffline = false
    /// Photos taken since the app opened: only these announce "Posted · Undo" when they
    /// land. One from before a relaunch (a call the app died during, or a retry) just turns
    /// into its posted card: the server answers a resend of a stored post as posted, and
    /// the toast would be about a shot taken long before.
    private var takenThisLaunch: Set<String> = []
    /// The last post given up as `.rejected`. The UI says its `title` ("That photo can't be
    /// posted.", or the server's reason) once and sets it back to nil.
    @Published var lastRejection: PostRejection?

    private let uploader: any PhotoUploading
    private let storedCheck: StoredPostCheck
    /// Where the photos just uploaded go for their posted cards (`PostPhotoImage` reads
    /// the shared one). Tests each have their own, so none evicts another's.
    let photoCache: PostedPhotoCache
    private let folder: URL
    /// The night a queued photo belongs to. nil: deleted on this phone, or signed out
    /// (which clears the nights).
    private let eventLookup: @MainActor (String) -> NightEvent?
    /// Whether this account can post (a username), read at the shot and before each send.
    private let identity: @MainActor () -> PostingIdentity
    private let now: @MainActor () -> Date
    private let saveLocal: @MainActor (UIImage, String, Date) -> StoryAsset?
    private let deleteLocal: @MainActor (String) -> Void
    private let saveParts: @MainActor (Data, Data, String) -> Void
    private let readQueue: @MainActor (URL) throws -> Data?
    /// Events, non-fatals and breadcrumbs. `AppContainer` gives the app's center the real one.
    var monitoring: any Monitoring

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
    /// The network watch (`watchConnectivity`), and whether the network was there at its
    /// last report (nil before the first).
    private var pathMonitor: NWPathMonitor?
    private var pathWasSatisfied: Bool?

    /// Readable once the phone has been unlocked after a restart, so a drain that runs on
    /// after the screen locks can still read and write. The JPEGs only wait here until
    /// they upload; the photo itself stays in `NightPhotoStore` (complete protection).
    private static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    init(
        uploader: any PhotoUploading,
        folder: URL,
        eventLookup: @escaping @MainActor (String) -> NightEvent?,
        identity: @escaping @MainActor () -> PostingIdentity = { PostingIdentity.username },
        now: @escaping @MainActor () -> Date = { Date() },
        saveLocal: @escaping @MainActor (UIImage, String, Date) -> StoryAsset? = { image, eventId, date in
            NightPhotoStore.save(image, eventId: eventId, takenAt: date)
        },
        deleteLocal: @escaping @MainActor (String) -> Void = { NightPhotoStore.delete(id: $0) },
        saveParts: @escaping @MainActor (Data, Data, String) -> Void = { NightPhotoStore.saveParts(main: $0, inset: $1, for: $2) },
        readQueue: @escaping @MainActor (URL) throws -> Data? = { try PhotoPostCenter.readQueueFile(at: $0) },
        storedCheck: StoredPostCheck = .standard,
        photoCache: PostedPhotoCache = .shared,
        monitoring: any Monitoring = SilentMonitoring()
    ) {
        self.monitoring = monitoring
        self.storedCheck = storedCheck
        self.photoCache = photoCache
        self.uploader = uploader
        self.folder = folder
        self.eventLookup = eventLookup
        self.identity = identity
        self.now = now
        self.saveLocal = saveLocal
        self.deleteLocal = deleteLocal
        self.saveParts = saveParts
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

    /// Saves `composite` to the night on this phone and queues `main` (the big photo of the
    /// post) and `inset` (the small one) to post with `stamp`. Returns the saved photo,
    /// which `delete` (and Undo) take. nil when nothing was queued: an incognito night (the
    /// photo is still saved on the phone, and never uploaded), or the photo couldn't be saved.
    @discardableResult
    func post(image composite: UIImage, main: UIImage, inset: UIImage?, event: NightEvent, stamp: PhotoStamp) -> StoryAsset? {
        let takenAt = now()
        guard let asset = saveLocal(composite, event.id, takenAt),
              queuesUpload(for: event),
              let mainJPEG = PostJPEG.mainJPEG(main)
        else { return nil }
        let insetJPEG = inset.flatMap { PostJPEG.insetJPEG($0) }
        return enqueue(asset: asset, main: mainJPEG, inset: insetJPEG, event: event, stamp: stamp, takenAt: takenAt)
    }

    /// The cameras' way in: `post`, with the composite and the upload JPEGs made off the
    /// main actor first, so the camera closes without a hitch. The composite comes back
    /// no bigger than the night's own copy, so saving it is one quick encode. Taken at the
    /// moment this is called. Says what became of the shot, so the camera can say so too.
    /// `main` and `inset` are the big and small photos as the camera arranged them.
    func postCapture(main: UIImage, inset: UIImage?, event: NightEvent, stamp: PhotoStamp) async -> CaptureOutcome {
        let takenAt = now()
        let uploads = queuesUpload(for: event)
        // Locking the phone right after the shot still saves it and posts it: held until
        // the queue has had its turn, whose upload holds the app on its own from then on.
        let hold = BackgroundHold("Saving a night photo")
        defer {
            Task { @MainActor [weak self] in
                await self?.waitUntilIdle()
                hold.end()
            }
        }
        let made = await Task.detached(priority: .userInitiated) {
            CapturedJPEGs.make(main: main, inset: inset, uploads: uploads)
        }.value
        guard let asset = saveLocal(made.composite, event.id, takenAt) else { return .notSaved }
        if let parts = made.parts { saveParts(parts.main, parts.inset, asset.id) }
        guard uploads else { return .savedPrivately }
        guard let main = made.main,
              let queued = enqueue(asset: asset, main: main, inset: made.inset, event: event, stamp: stamp,
                                   takenAt: takenAt)
        else { return .savedNotQueued }
        return .queued(queued)
    }

    /// Whether a shot on `event` is queued to post: never on an incognito night, and never
    /// when this account is known to have no username. A profile not loaded yet may post
    /// (`PostingIdentity.unknown`).
    private func queuesUpload(for event: NightEvent) -> Bool {
        !event.isIncognito && identity().mayPost
    }

    /// Whether `post`, one of mine, was taken on this phone: it is linked to its photo in
    /// the night here, which deleting the post removes too (`deletePost`).
    func isOnThisPhone(_ post: PhotoPost) -> Bool {
        links.contains { $0.photoId == post.id && $0.startedAt == post.startedAt }
    }

    /// The post made from the photo `assetId` of this phone, if it was posted from here.
    func link(forPhoto assetId: String) -> PostLink? {
        links.first { $0.localAssetId == assetId }
    }

    /// The big and small photos of the photo `assetId` while its post waits in the queue.
    func queuedParts(forPhoto assetId: String) -> (main: URL, inset: URL)? {
        guard let id = link(forPhoto: assetId)?.photoId,
              FileManager.default.fileExists(atPath: insetFile(id).path) else { return nil }
        return (mainFile(id), insetFile(id))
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
        // event.startTime in whole seconds, which survive the phone storing the night.
        let startedAt = SharedNight.startMs(ofLocalNight: event.startTime)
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
        takenThisLaunch.insert(photoId)
        monitoring.step("enqueue", "photo=\(Breadcrumb.short(photoId)) event=\(Breadcrumb.short(event.id)) night=\(startedAt)")
        save()
        resume()
        return asset
    }

    /// "Retry" on a post that couldn't post: due again now.
    func retry(_ localAssetId: String) {
        retry(localAssetIds: [localAssetId])
    }

    /// "Retry" on several posts that couldn't post (the collapsed row of an ended night's):
    /// each due again now, with a fresh failed-precondition window.
    func retry(localAssetIds: [String]) {
        let ids = Set(localAssetIds)
        let t = now()
        var changed = false
        for i in pending.indices where pending[i].state == .failed && ids.contains(pending[i].localAssetId) {
            pending[i].state = .waiting
            pending[i].nextAttemptAt = t
            pending[i].notLiveYetSince = nil
            changed = true
        }
        guard changed else { return }
        save()
        resume()
    }

    /// "Discard" on posts that couldn't post: they leave the queue, with their upload JPEGs,
    /// and are never sent again; each photo stays in its night on this phone. The link to
    /// the photo stays too: if an earlier call did land with its answer lost, deleting the
    /// photo later still deletes that post.
    func discard(localAssetIds: [String]) {
        let ids = Set(localAssetIds)
        let gone = pending.filter { $0.state == .failed && ids.contains($0.localAssetId) }
        guard !gone.isEmpty else { return }
        gone.forEach { removeEntry(photoId: $0.photoId) }
        save()
    }

    /// My own night's posts as Firestore delivers them. A queued or failed entry already
    /// among them did post (its answer was lost, then a retry was refused), so it goes; a
    /// posted one kept for the feed has been shown, so it goes too.
    func reconcile(with posts: [PhotoPost]) {
        let posted = Set(posts.map(\.id))
        if confirmed.contains(where: { posted.contains($0.id) }) {
            confirmed.removeAll { posted.contains($0.id) }
        }
        if awaitingFeed.contains(where: { posted.contains($0.photoId) }) {
            awaitingFeed.removeAll { posted.contains($0.photoId) }
        }
        let done = pending.filter { posted.contains($0.photoId) }
        guard !done.isEmpty else { return }
        monitoring.step("reconcile", "cleared=" + done.map { Breadcrumb.short($0.photoId) }.joined(separator: ","))
        for entry in done {
            // Brought by the listener, often before the call answers (the server reads twice
            // more after storing it): its card shows what was uploaded at once, and a photo
            // taken since the app opened still says "Posted · Undo", once. The call coming
            // back then finds nothing left to do.
            if let post = posts.first(where: { $0.id == entry.photoId }) {
                photoCache.store(try? Data(contentsOf: mainFile(entry.photoId)), for: post.mainURL)
                photoCache.store(try? Data(contentsOf: insetFile(entry.photoId)), for: post.insetURL)
            }
            let shared = eventLookup(entry.eventId).map { !$0.isIncognito } ?? false
            if takenThisLaunch.remove(entry.photoId) != nil, shared {
                monitoring.step("didPost", "photo=\(Breadcrumb.short(entry.photoId)) from=listener")
                didPost.send(PostedNotice(photoId: entry.photoId, localAssetId: entry.localAssetId))
            }
        }
        done.forEach { removeEntry(photoId: $0.photoId) }
        save()
    }

    /// Looks for a waiting post on the server. There, it has posted: shown and said like any
    /// other (`posted`), with the photo just uploaded drawn at once. True once it is no
    /// longer waiting (posted now, or gone from the queue meanwhile).
    @discardableResult
    func confirmIfStored(photoId: String, startedAt: Int64) async -> Bool {
        guard index(of: photoId) != nil else { return true }
        let found = try? await uploader.stored(startedAt: startedAt, photoId: photoId)
        monitoring.step("check", "photo=\(Breadcrumb.short(photoId)) found=\(found != nil)")
        guard let post = found else { return false }
        guard let i = index(of: photoId) else { return true }
        photoCache.store(try? Data(contentsOf: mainFile(photoId)), for: post.mainURL)
        photoCache.store(try? Data(contentsOf: insetFile(photoId)), for: post.insetURL)
        posted(pending[i], answer: post)
        return true
    }

    /// Keeps `entry`, which just posted, standing in as "Posted" until the feed shows it.
    private func holdForFeed(_ entry: QueuedPost) {
        guard !awaitingFeed.contains(where: { $0.photoId == entry.photoId }) else { return }
        awaitingFeed.append(entry)
    }

    // MARK: Deleting

    /// Deletes the photo on this phone and, if it posted or may have, the post. A post
    /// still uploading is waited for, then deleted by the same photoId (the server's
    /// delete is idempotent). A photo that was never sent just leaves the queue.
    func delete(localAssetId: String) async {
        deleteLocal(localAssetId)
        awaitingFeed.removeAll { $0.localAssetId == localAssetId }
        let link = links.first { $0.localAssetId == localAssetId }
        if let photoId = link?.photoId { confirmed.removeAll { $0.id == photoId } }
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
        confirmed.removeAll { $0.id == post.id }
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
        confirmed = []
        takenThisLaunch = []
        awaitingFeed = []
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
        guard !queueUnreadable else { return }
        guard drainTask == nil else {
            // A drain is out on a call. Entries whose night just went (deleted, or turned
            // incognito) leave "Posting…" now rather than once that call is back.
            sweep()
            return
        }
        drainTask = Task { [weak self] in
            await self?.drain()
        }
    }

    /// The network came back, or the app came to the front: every waiting post is due now
    /// instead of at the end of its back-off, and the queue runs. The 5 s spacing still
    /// holds (`nextDue`, `scheduleWake`). Failed posts ("Couldn't post") wait for Retry.
    func makeDueNow() {
        let t = now()
        var changed = false
        for i in pending.indices where pending[i].state == .waiting && pending[i].nextAttemptAt > t {
            pending[i].nextAttemptAt = t
            changed = true
        }
        if changed { save() }
        resume()
    }

    /// Calls `makeDueNow` each time the network comes back. The shared center only.
    func watchConnectivity() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            // Delivered on the main queue; hop onto the main actor to touch the queue.
            Task { @MainActor [weak self] in
                self?.pathChanged(satisfied: satisfied)
            }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor
    }

    private func pathChanged(satisfied: Bool) {
        let wasSatisfied = pathWasSatisfied
        pathWasSatisfied = satisfied
        if isOffline == satisfied { isOffline = !satisfied }
        // Only a return: the first report says where the network stands, and launch and
        // the foreground run the queue already.
        guard satisfied, wasSatisfied == false else { return }
        makeDueNow()
    }

    /// Returns once no drain is running: for tests, and for the background holds that
    /// last until the queue has had its turn.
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
    /// or signed out) or turned incognito, or this account has no username (photos taken
    /// before one existed never post later). Entries that never went are forgotten after
    /// `forgetAfter`.
    private func sweep() {
        // A posted photo kept for the feed stops showing as on its way with its night.
        var nightGone: Set<String> = []
        for entry in awaitingFeed {
            if let event = eventLookup(entry.eventId), !event.isIncognito { continue }
            nightGone.insert(entry.photoId)
        }
        if !nightGone.isEmpty { awaitingFeed.removeAll { nightGone.contains($0.photoId) } }
        let t = now()
        // Only a profile known to have no username drops anything: one not loaded yet
        // (a cold start) posts as usual.
        let noUsername = identity() == .noUsername
        var changed = false
        for entry in pending where entry.state != .uploading {
            if !noUsername, let event = eventLookup(entry.eventId), !event.isIncognito {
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
    /// Nothing is sent once this account is known to have no username (`sweep` drops what
    /// is left); a profile not loaded yet may post.
    private func nextDue() -> QueuedPost? {
        guard identity().mayPost else { return nil }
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
                monitoring.event(.photoUploadFailed(step: "read", code: "missing_file"))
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
        monitoring.step("upload", "photo=\(Breadcrumb.short(entry.photoId)) attempt=\(pending[start].attempts)")
        monitoring.event(.photoUploadStarted)

        inFlightPhotoId = entry.photoId
        // Locking the phone now doesn't freeze the call halfway.
        let hold = BackgroundHold("Posting a night photo")
        var callError: Error?
        var answer: PhotoPost?
        // While the call is out, the post itself is looked for on the server: found, it has
        // posted, whatever becomes of the call (an answer late, lost or unreadable), and
        // its card, the preview and "Posted · Undo" say so now.
        let photoId = entry.photoId
        let startedAt = entry.startedAt
        let check = storedCheck
        let lookout = Task { [weak self] in
            try? await Task.sleep(for: check.after)
            while !Task.isCancelled {
                guard let self else { return }
                if await self.confirmIfStored(photoId: photoId, startedAt: startedAt) { return }
                try? await Task.sleep(for: check.every)
            }
        }
        do {
            answer = try await uploader.post(payload)
        } catch {
            callError = error
        }
        lookout.cancel()
        if let callError {
            let error = callError as NSError
            monitoring.step("answer", "photo=\(Breadcrumb.short(entry.photoId)) ok=false "
                + "status=\(PostRetryPolicy.status(callError)) code=\(error.domain):\(error.code)")
        } else {
            monitoring.step("answer", "photo=\(Breadcrumb.short(entry.photoId)) ok=true parsed=\(answer != nil)")
        }
        hold.end()
        inFlightPhotoId = nil
        lastCallAt = now()
        let waiters = inFlightWaiters
        inFlightWaiters = []
        waiters.forEach { $0.resume() }

        // Deleted, or seen posted, while the call was out: nothing left to do here.
        guard let i = index(of: entry.photoId) else {
            monitoring.step("answer-after", "photo=\(Breadcrumb.short(entry.photoId)) already-gone")
            return
        }
        guard let failure = callError else {
            if let answer {
                photoCache.store(payload.mainJpeg, for: answer.mainURL)
                photoCache.store(payload.insetJpeg, for: answer.insetURL)
            }
            posted(pending[i], answer: answer)
            return
        }
        let kind = PostRetryPolicy.classify(failure)
        // A call that failed on the way back (a timeout, a dropped connection) may have
        // stored the post: then it posted, and isn't sent again.
        if kind == .transient, await confirmIfStored(photoId: entry.photoId, startedAt: entry.startedAt) {
            return
        }
        // The lookup awaited: the entry may have moved, or gone (deleted meanwhile).
        guard let at = index(of: entry.photoId) else { return }
        // An account without a username was never meant to post: not a failure.
        if kind != .noUsername {
            monitoring.event(.photoUploadFailed(
                step: "call",
                code: (failure as NSError).userInfo[FirebaseManager.callableStatusKey] as? String
                    ?? MonitoringPrivacy.code(of: failure)))
        }
        if kind == .notLiveYet, pending[at].notLiveYetSince == nil {
            // Its window counts from the server's first answer, not from the shot.
            pending[at].notLiveYetSince = now()
        }
        let current = pending[at]
        if let next = PostRetryPolicy.next(after: kind, attempts: current.attempts, takenAt: current.takenAt,
                                          notLiveYetSince: current.notLiveYetSince, now: now()) {
            pending[at].state = .waiting
            pending[at].nextAttemptAt = next
        } else if kind == .noUsername {
            // Never meant to post: dropped without a word, and it never will. The photo
            // stays in the night on this phone.
            removeEntry(photoId: entry.photoId)
            links.removeAll { $0.photoId == entry.photoId }
        } else if kind == .rejected {
            // Given up on: a non-fatal, domain and code only (the server's message can
            // quote what the person typed).
            monitoring.error(failure, where: "photo.upload")
            removeEntry(photoId: entry.photoId)
            lastRejection = PostRejection(post: current, title: PhotoRejectionCopy.title(for: failure))
        } else {
            monitoring.error(failure, where: "photo.upload")
            pending[at].state = .failed
        }
        save()
    }

    /// `entry` just posted, `answer` the server's description of it (nil if unreadable).
    /// Normally its posted card shows at once (`confirmed`), with "Posted · Undo" for a
    /// photo taken since the app opened. If its night turned incognito or was deleted while
    /// the call was out, the post must not stay up: a delete by the same photoId is queued,
    /// and sent before the drain ends.
    private func posted(_ entry: QueuedPost, answer: PhotoPost?) {
        monitoring.event(.photoUploadOK)
        if let event = eventLookup(entry.eventId), !event.isIncognito {
            // The posted card from the server's answer, at once: never "Posting…" once it
            // has posted. The entry stands in as "Posted" until the feed shows the post
            // (its answer unreadable, or its night not listed yet). Added before the entry
            // leaves, so no update ever has it in neither list.
            monitoring.step("posted", "photo=\(Breadcrumb.short(entry.photoId)) shown answer=\(answer != nil)")
            if let answer, answer.id == entry.photoId,
               !confirmed.contains(where: { $0.id == answer.id }) {
                confirmed.append(answer)
            }
            holdForFeed(entry)
            removeEntry(photoId: entry.photoId)
            if takenThisLaunch.remove(entry.photoId) != nil {
                monitoring.step("didPost", "photo=\(Breadcrumb.short(entry.photoId)) from=answer")
                didPost.send(PostedNotice(photoId: entry.photoId, localAssetId: entry.localAssetId))
            }
        } else {
            monitoring.step("posted", "photo=\(Breadcrumb.short(entry.photoId)) takenDown")
            removeEntry(photoId: entry.photoId)
            links.removeAll { $0.photoId == entry.photoId }
            queueDelete(PendingDelete(startedAt: entry.startedAt, photoId: entry.photoId))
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
        // Nothing is sent without a username (`nextDue`): no wake for posts then, or the
        // queue would spin.
        let canPost = identity().mayPost
        if canPost, var postDue = pending.filter({ $0.state == .waiting }).map(\.nextAttemptAt).min() {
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
        // A short wait is the 5 s spacing (a second shot right after the first): the app is
        // held through it and that drain, so both post even if the phone locks meanwhile.
        let holdsThroughWait = delay <= Self.spacing + 1
        wakeTask = Task { @MainActor [weak self] in
            let hold = holdsThroughWait ? BackgroundHold("Waiting to post a night photo") : nil
            defer { hold?.end() }
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.resume()
            await self?.waitUntilIdle()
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
        // An Undo just before locking the phone still takes the post down.
        let hold = BackgroundHold("Deleting a night photo")
        defer { hold.end() }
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
