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

/// The night camera's preview: the photo exactly as it will post (the big photo, the small
/// one in its corner, the stamp), nothing to edit, and one button. "Post" sends it and
/// follows it until it is out; ✕ discards it and goes back to the camera. A photo that stays
/// on the phone says "Save", with the line saying why.
struct PostPreviewScreen: View {
    let shot: TakenShot
    let phase: PostProgress.Phase
    /// "Post", or "Save" for a photo that stays on the phone.
    let keepsOnPhone: Bool
    /// Why it stays on the phone (`PhotoPosting.privateLine`), under the stamp.
    let privateLine: String?
    let onPost: () -> Void
    let onDiscard: () -> Void
    let onClose: () -> Void

    @State private var controlsHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            topBar
            GeometryReader { geometry in
                let size = NightCameraView.previewSize(fitting: geometry.size)
                photo(size: size)
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            }
            VStack(spacing: 0) {
                stampLine
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                bottomBar
                    .padding(.horizontal, 24)
                    .padding(.top, 14)
                    .padding(.bottom, 12)
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                controlsHeight = height
            }
        }
        .background(Color.black.ignoresSafeArea())
        .animation(.easeOut(duration: 0.2), value: phase)
        // "Posted · Undo" lands while this is up: above the button, never on it.
        .raisesToasts(by: controlsHeight, releaseAtOnce: true)
    }

    private var buttonTitle: String { keepsOnPhone ? "Save" : "Post" }

    /// ✕ only before Post: once sent, the button says how it is going.
    private var topBar: some View {
        HStack {
            if phase == .ready {
                Button(action: onDiscard) {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Discard photo")
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }

    /// Placed by `DualCaptureLayout`, like the live preview just before and the post after.
    private func photo(size: CGSize) -> some View {
        let insetRect = DualCaptureLayout.insetRect(in: size)
        let scale = DualCaptureLayout.scale(for: size)
        let insetShape = RoundedRectangle(cornerRadius: DualCaptureLayout.cornerRadius * scale, style: .continuous)
        return ZStack(alignment: .topLeading) {
            Image(uiImage: shot.main)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
            if let small = shot.inset {
                Image(uiImage: small)
                    .resizable()
                    .scaledToFill()
                    .frame(width: insetRect.width, height: insetRect.height)
                    .clipShape(insetShape)
                    .overlay {
                        insetShape.strokeBorder(Color.white, lineWidth: DualCaptureLayout.borderWidth * scale)
                    }
                    .offset(x: insetRect.minX, y: insetRect.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: DualPreviewView.mainCornerRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your photo, \(shot.stamp.spokenText)")
        .accessibilityAddTraits(.isImage)
        .accessibilityActions {
            if phase == .ready {
                Button(buttonTitle, action: onPost)
                Button("Discard photo", action: onDiscard)
            }
        }
    }

    /// The stamp as it was at the shutter, which is what posts.
    private var stampLine: some View {
        let stamp = shot.stamp.clampedToServerLimits()
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                if let glyph = stamp.glyph {
                    Text(glyph)
                        .font(.subheadline)
                }
                PhotoStampLabel(stamp: stamp, font: .subheadline.weight(.medium))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .environment(\.colorScheme, .dark)
            .accessibilityHidden(true)
            if let privateLine {
                Text(privateLine)
                    .font(.caption)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// As tall as the camera's shutter row, so nothing jumps.
    @ViewBuilder
    private var bottomBar: some View {
        Group {
            switch phase {
            case .ready:
                Button(action: onPost) {
                    pill { Text(buttonTitle) }
                }
                .buttonStyle(HubCardPressStyle())
                .accessibilityHint(keepsOnPhone ? "Saves it to your night" : "Posts it to your friends")
            case .posting:
                pill {
                    ProgressView()
                        .tint(.black)
                    Text("Posting…")
                }
                .opacity(0.85)
                .accessibilityElement(children: .combine)
            case .posted:
                pill {
                    Image(systemName: "checkmark")
                    Text("Posted")
                }
                .accessibilityElement(children: .combine)
            case .saved:
                pill {
                    Image(systemName: "checkmark")
                    Text("Saved")
                }
                .accessibilityElement(children: .combine)
            case .slow:
                closing("Still posting. You can close; it will finish on its own.")
            case .rejected(let reason):
                closing(reason)
            case .done:
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, minHeight: 72)
    }

    private func pill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            content()
        }
        .font(.headline)
        .foregroundStyle(.black)
        .frame(maxWidth: 320, minHeight: 54)
        .background(
            LinearGradient(colors: [AppColors.accentWarm, AppColors.accent],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: Capsule()
        )
        .contentShape(Capsule())
    }

    /// The reason or the wait, and Close.
    private func closing(_ message: String) -> some View {
        VStack(spacing: 12) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(AppColors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onClose) {
                Text("Close")
                    .font(.headline)
                    .foregroundStyle(AppColors.text)
                    .frame(maxWidth: 320, minHeight: 50)
                    .background(Color.white.opacity(0.14), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(HubCardPressStyle())
        }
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
