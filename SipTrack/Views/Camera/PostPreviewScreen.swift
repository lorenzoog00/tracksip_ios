import SwiftUI
import UIKit
import Combine

/// A shot on the preview: the photos as the camera arranged them (the big one, then the
/// small one or nil) and the stamp as it was at the shutter, which is what posts. Held in
/// memory only: nothing is saved or queued before Post, so Discard (or the app dying on
/// the preview) leaves nothing behind.
struct TakenShot: Identifiable {
    let id = UUID()
    let main: UIImage
    let inset: UIImage?
    let stamp: PhotoStamp
    /// About when the shutter fired: the shot is made as the photos come back.
    let takenAt = Date()
}

/// What the preview's button says once Post is tapped, following the shot through the
/// queue: the owner watches it go out where he tapped Post.
@MainActor
final class PostProgress: ObservableObject {
    enum Phase: Equatable {
        /// Not sent yet: "Post" (or "Save" for a photo that stays on the phone).
        case ready
        /// Queued and going up: "Posting…".
        case posting
        /// The server confirmed it: "Posted ✓", then the camera closes.
        case posted
        /// Kept on the phone (incognito, no username): "Saved ✓", then the camera closes.
        case saved
        /// No answer after `slowAfter`, or no network: it finishes on its own after Close.
        case slow
        /// The server turned it down for good: its reason, and Close.
        case rejected(String)
        /// It couldn't be saved or queued: the toast says so as the camera closes.
        case done
    }

    /// No answer by then: "Still posting", and the camera may be closed.
    nonisolated static let slowAfter: Duration = .seconds(8)
    /// "Posted ✓" stays this long before the camera closes.
    nonisolated static let closeAfterPosted: Duration = .milliseconds(600)
    /// "Saved ✓" stays this long.
    nonisolated static let closeAfterSaved: Duration = .milliseconds(500)

    @Published private(set) var phase: Phase = .ready

    private let center: PhotoPostCenter
    /// The night photo this shot became, once queued.
    private var assetId: String?
    /// Photos confirmed while the shot was still being saved and queued: the answer can
    /// come before `track` hears which photo is ours.
    private var confirmed: Set<String> = []
    private var postedWatch: AnyCancellable?
    private var rejectionWatch: AnyCancellable?
    private var queueWatch: AnyCancellable?
    private var slowTimer: Task<Void, Never>?

    init(center: PhotoPostCenter = .shared) {
        self.center = center
    }

    /// Post was tapped. A photo that posts is watched from now on, so a quick answer is
    /// never missed.
    func start(posts: Bool) {
        reset()
        phase = .posting
        guard posts else { return }
        postedWatch = center.didPost.sink { [weak self] notice in
            self?.heard(notice.localAssetId)
        }
    }

    /// What became of the shot (`NightPhotoCapture.post`).
    func finished(_ outcome: CaptureOutcome) {
        switch outcome {
        case .queued(let asset):
            track(asset.id)
        case .savedPrivately:
            stopWatching()
            phase = .saved
        case .savedNotQueued, .notSaved:
            stopWatching()
            phase = .done
        }
    }

    /// Close tapped. A rejection said here isn't said again after the camera goes
    /// (`PhotoPostCenter.lastRejection` is said once, then set back to nil).
    func closing() {
        guard case .rejected = phase, let id = assetId,
              center.lastRejection?.post.localAssetId == id else { return }
        center.lastRejection = nil
    }

    /// Back to "Post": the shot was discarded.
    func reset() {
        stopWatching()
        assetId = nil
        confirmed = []
        phase = .ready
    }

    private func track(_ id: String) {
        assetId = id
        if confirmed.contains(id) {
            settle(.posted)
            return
        }
        rejectionWatch = center.$lastRejection.sink { [weak self] rejection in
            guard let self, let rejection, rejection.post.localAssetId == id else { return }
            self.settle(.rejected(rejection.title))
        }
        // Out of the queue with neither "Posted" nor a reason: dropped without a word (its
        // night turned incognito or went while the call was out, or there is no username).
        // Then it won't "finish on its own": the camera just closes. A post that went
        // through is held for the feed first and hears `didPost` next; a turned-down one
        // hears its rejection right after, before the next turn.
        queueWatch = center.$pending.sink { [weak self] pending in
            guard !pending.contains(where: { $0.localAssetId == id }) else { return }
            Task { @MainActor [weak self] in
                await Task.yield()
                guard let self, self.assetId == id else { return }
                let posted = self.confirmed.contains(id)
                    || self.center.awaitingFeed.contains { $0.localAssetId == id }
                if !posted { self.settle(.done) }
            }
        }
        if center.isOffline {
            phase = .slow
            return
        }
        let wait = Self.slowAfter
        slowTimer = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self, self.phase == .posting else { return }
            self.phase = .slow
        }
    }

    private func heard(_ localAssetId: String) {
        confirmed.insert(localAssetId)
        guard localAssetId == assetId else { return }
        settle(.posted)
    }

    /// The last word: the watches stop. "Still posting" can still turn into "Posted".
    private func settle(_ final: Phase) {
        guard phase == .posting || phase == .slow else { return }
        stopWatching()
        phase = final
    }

    private func stopWatching() {
        postedWatch = nil
        rejectionWatch = nil
        queueWatch = nil
        slowTimer?.cancel()
        slowTimer = nil
    }
}

/// The night camera's preview (`PostPreviewContent`): the shot as it will post, with its
/// stamp as it was at the shutter and the night's time out.
struct PostPreviewScreen: View {
    let shot: TakenShot
    let phase: PostProgress.Phase
    /// "Post", or "Save" for a photo that stays on the phone.
    let keepsOnPhone: Bool
    /// Why it stays on the phone (`PhotoPosting.privateLine`).
    let privateLine: String?
    let onPost: () -> Void
    let onDiscard: () -> Void
    let onClose: () -> Void

    @EnvironmentObject private var appState: AppState

    var body: some View {
        PostPreviewContent(
            main: shot.main,
            inset: shot.inset,
            row: PostStampRow(shot.stamp, takenAt: shot.takenAt, nightStart: appState.activeEvent?.startTime),
            phase: phase,
            keepsOnPhone: keepsOnPhone,
            privateLine: privateLine,
            onPost: onPost,
            onDiscard: onDiscard,
            onClose: onClose
        )
    }
}

/// Waking `postNightPhoto` as a night camera opens, or the app comes back with a night
/// running, so the post a moment later lands on a warm server: at most once a minute.
nonisolated enum PostWarmUp {
    static let spacing: TimeInterval = 60

    static func isDue(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= spacing || now < last
    }
}
