import SwiftUI
import UIKit

/// A post's photos, like BeReal: the big one with the small one inset in a corner (tap the
/// inset to swap the two, drag it anywhere and it settles in the nearest corner), held to see
/// the big one whole, pinched to grow and move it in its frame (the inset steps aside meanwhile),
/// double tapped to react. Its stamp is a row under it (`PostStamp`). Swaps, moves and
/// holds are this viewer's own and never saved. One element for VoiceOver, with an
/// action for each of those.
struct PostPhoto: View {
    let post: PhotoPost
    /// What VoiceOver says for it: whose, the stamp and when.
    let accessibilityText: String
    /// Changes with each double tap: the 🍻 pops on the photo.
    let pop: Int
    let onDoubleTap: () -> Void
    /// Two fingers are on the photo (true), or left it (false).
    let onZoom: (Bool) -> Void
    /// Where this photo is among its night's, in the card's pager; nil when it is the only one.
    var pager: PhotoPager? = nil
    /// Where the small photo sits until it is dragged: top-left, where the camera put it.
    var initialCorner = PostInsetCorner.topLeading

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.socialServices) private var services
    @State private var swapped = false
    @State private var wholeForVoiceOver = false
    @AccessibilityFocusState private var focused: Bool
    /// Where the inset was carried, until then where the camera put it.
    @State private var movedCorner: PostInsetCorner?
    private var corner: PostInsetCorner { movedCorner ?? initialCorner }
    /// Reloads asked for per photo, and the photos that couldn't load.
    @State private var reloads: [URL: Int] = [:]
    @State private var failed: Set<URL> = []

    var body: some View {
        let shape = PostStamp.photoShape
        Color.clear
            .aspectRatio(3 / 4, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay { GeometryReader { proxy in photos(in: proxy.size) } }
            .overlay { ReactionPop(trigger: pop, reduceMotion: reduceMotion) }
            .clipShape(shape)
            .contentShape(shape)
            // The hold is each photo's own, under this: a tap lifts before the hold shows,
            // so a double tap reacts and never hides the small photo.
            .onTapGesture(count: 2, perform: onDoubleTap)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(failed.isEmpty ? accessibilityText : String(localized: "\(accessibilityText), photo didn't load"))
            .accessibilityValue(pager.map { String(localized: "Photo \($0.index + 1) of \($0.count)") } ?? "")
            .accessibilityAddTraits(.isImage)
            .accessibilityActions { voiceOverActions }
            .accessibilityFocused($focused)
            .onChange(of: focused) { _, focused in
                if !focused, wholeForVoiceOver { wholeForVoiceOver = false }
            }
            .onDisappear { wholeForVoiceOver = false }
    }

    /// The two photos with their moves (`DualPhoto`), each loaded as the feed loads photos.
    private func photos(in size: CGSize) -> some View {
        let pixels = FeedPhotoLoader.pixels(forWidth: size.width, scale: displayScale)
        let inset = post.feedInset
        return DualPhoto(size: size, hasInset: inset != nil, swapped: $swapped,
                         whole: $wholeForVoiceOver,
                         corner: Binding { corner } set: { movedCorner = $0 },
                         onZoom: onZoom, haptic: { services.haptic(.selection) }) { main, small in
            image(main ? post.feedMain : inset ?? post.feedMain,
                  preview: main ? post.preview : nil, pixels: pixels, small: small)
        }
    }

    /// One of the two photos, loaded, retried and reported as failed on its own.
    private func image(_ source: FeedPhotoSource, preview: Data?, pixels: CGSize, small: Bool) -> some View {
        let url = source.url
        return PostPhotoImage(source: source, preview: preview, pixels: pixels, small: small,
                              reload: reloads[url] ?? 0,
                              onRetry: { reloads[url, default: 0] &+= 1 },
                              onFailedChange: { didFail in
                                  if didFail { _ = failed.insert(url) } else { _ = failed.remove(url) }
                              })
    }

    /// The big photo shrinks into the inset while the inset grows to fill the frame.
    private func swap() {
        services.haptic(.selection)
        withAnimation(reduceMotion ? nil : DSMotion.travel) { swapped.toggle() }
    }

    /// VoiceOver's move: the next corner round, said aloud, since nothing else tells where it went.
    private func moveForVoiceOver() {
        let next = corner.next
        services.haptic(.selection)
        withAnimation(reduceMotion ? nil : PostInsetDrag.settle) { movedCorner = next }
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Small photo \(next.spokenName)"))
    }

    /// The small photo fades out or back in.
    private func fade(_ change: () -> Void) {
        withAnimation(.easeOut(duration: PostWholePhoto.fade), change)
    }

    /// React, swap, show it whole, move the small photo, and reload one that didn't load
    /// ("Tap to retry" is inside the one element, out of VoiceOver's reach).
    @ViewBuilder
    private var voiceOverActions: some View {
        Button(PhotoDoubleTap.actionName, action: onDoubleTap)
        if post.insetURL != nil {
            Button("Swap photos", action: swap)
            Button(PostWholePhoto.actionName(showingWhole: wholeForVoiceOver)) {
                fade { wholeForVoiceOver.toggle() }
            }
            Button("Move small photo", action: moveForVoiceOver)
        }
        if !failed.isEmpty {
            Button("Reload photo") {
                for url in failed { reloads[url, default: 0] &+= 1 }
            }
        }
        if let pager {
            if pager.index < pager.count - 1 {
                Button("Next photo") { pager.select(pager.index + 1) }
            }
            if pager.index > 0 {
                Button("Previous photo") { pager.select(pager.index - 1) }
            }
        }
    }
}

/// An ended night's photos on one card, in the order they were taken, and which is on show.
struct PhotoPager {
    let posts: [PhotoPost]
    let index: Int
    /// Shows another of them: the card's pager scrolls to it, or a swipe already did.
    let select: (Int) -> Void

    var count: Int { posts.count }

    /// The photo on show and those a swipe away: their threads are held (`PhotoPostCard`), so
    /// their reactions and comments are in before the swipe.
    var nearby: [NightKey] {
        posts.indices.filter { abs($0 - index) <= 1 }.map { page in
            NightKey(owner: posts[page].owner, startedAt: posts[page].startedAt, photoId: posts[page].id)
        }
    }
}

/// A night's photos as one card: holds which one is on show and hands `card` the photo with
/// its pager (nil for a single photo). It opens on the night's first photo, and a swipe
/// goes on through the night.
struct NightPhotoCarousel<Card: View>: View {
    /// Oldest first (`FeedCard.pages`).
    let pages: [PhotoFeedItem]
    @ViewBuilder let card: (PhotoFeedItem, PhotoPager?) -> Card

    @State private var index = 0

    var body: some View {
        if !pages.isEmpty {
            let shown = min(index, pages.count - 1)
            card(pages[shown],
                 pages.count > 1 ? PhotoPager(posts: pages.map(\.post), index: shown, select: select) : nil)
        }
    }

    private func select(_ page: Int) {
        index = min(max(page, 0), pages.count - 1)
    }
}

/// A post's big photo, small, loaded like the feed's: the two photos of a ¡Salud!.
struct PostThumb: View {
    let post: PhotoPost
    let width: CGFloat

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous)
        PostPhotoImage(source: post.feedMain, preview: post.preview,
                       pixels: FeedPhotoLoader.pixels(forWidth: width, scale: displayScale), small: true,
                       reload: 0, onRetry: {}, onFailedChange: { _ in })
            .frame(width: width, height: width * 4 / 3)
            .clipShape(shape)
            .overlay { shape.strokeBorder(DSColor.textPrimary, lineWidth: DSSize.hairline) }
            .accessibilityHidden(true)
    }
}

// MARK: - One photo

/// One of a post's two photos: drawn at once when it is at hand; while it loads, the post's
/// preview blurred (the big photo's), or without one the surface with the loading sweep; and
/// if it can't, a quiet placeholder that loads it again on a tap.
private struct PostPhotoImage: View {
    let source: FeedPhotoSource
    let preview: Data?
    /// What the photo is decoded to fill (`FeedPhotoLoader.pixels`).
    let pixels: CGSize
    /// The inset: a smaller retry placeholder.
    let small: Bool
    /// Bumped by a retry: a new identity loads it again.
    let reload: Int
    let onRetry: () -> Void
    /// True when the failure placeholder comes up, false when it goes.
    let onFailedChange: (Bool) -> Void

    @Environment(\.socialServices) private var services
    /// The photo as loaded here, and for which key: one that lands after the size changed
    /// never shows.
    @State private var loaded: (key: String, image: UIImage)?
    @State private var failed = false

    private var key: String { FeedPhotoLoader.key(source.url, pixels: pixels) }

    private var photo: UIImage? {
        if let loaded, loaded.key == key { return loaded.image }
        return services.cachedPhoto(source, pixels)
    }

    var body: some View {
        let photo = self.photo
        // Kept under a photo that loaded here: with both of them half faded, the dark behind
        // would show through.
        let blurred = photo == nil || loaded != nil ? preview.flatMap { services.preview($0, source.postedURL) } : nil
        ZStack {
            if let blurred {
                Image(uiImage: blurred)
                    .resizable()
                    .scaledToFill()
            }
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else if failed {
                failure
                    .onAppear { onFailedChange(true) }
                    .onDisappear { onFailedChange(false) }
            } else if blurred == nil {
                SkeletonSweepBand()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DSColor.surface)
        .task(id: key) { await load() }
        // Off screen, the photo is left to the loader's memory.
        .onDisappear { loaded = nil }
        .id(reload)
    }

    /// Loads the photo unless it is at hand; it fades in. A load cut off changes nothing.
    private func load() async {
        let key = self.key
        guard loaded?.key != key, pixels.width >= 1, pixels.height >= 1,
              services.cachedPhoto(source, pixels) == nil else { return }
        if failed { failed = false }
        do {
            let image = try await services.loadPhoto(source, pixels)
            guard !Task.isCancelled else { return }
            withAnimation(DSMotion.fade) {
                loaded = (key: key, image: image)
            }
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
    }

    /// The inset is under the swap button: a tap there swaps, and the photo, big now, offers
    /// the retry.
    private var failure: some View {
        Button(action: onRetry) {
            VStack(spacing: DSSpacing.xs) {
                Image(systemName: "arrow.clockwise")
                    .dsText(small ? .body : .title)
                if !small {
                    Text("Couldn't load this photo")
                        .dsText(.footnote)
                    Text("Tap to retry")
                        .dsText(.footnote, weight: .semibold)
                }
            }
            .foregroundStyle(DSColor.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DSColor.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Double-tap pop

/// The 🍻 a double tap sends, big on the photo: it pops in, holds a moment and fades, about a
/// second in all. A plain fade under Reduce Motion. Drawn only, never in the way.
private struct ReactionPop: View {
    let trigger: Int
    let reduceMotion: Bool

    private nonisolated struct Frame {
        var scale: CGFloat
        var opacity: Double
    }

    var body: some View {
        ZStack {
            // A ring that spreads out from the 🍻 and fades; none under Reduce Motion.
            if !reduceMotion {
                Circle()
                    .strokeBorder(DSColor.textPrimary, lineWidth: DSSize.hairline * 2)
                    .frame(width: DSSize.avatarLarge, height: DSSize.avatarLarge)
                    .keyframeAnimator(initialValue: 0.0, trigger: trigger) { content, progress in
                        content
                            .scaleEffect(0.6 + 2.4 * progress)
                            .opacity(progress == 0 ? 0 : 0.7 * (1 - progress))
                    } keyframes: { _ in
                        KeyframeTrack {
                            MoveKeyframe(0)
                            LinearKeyframe(0.01, duration: 0.05)
                            LinearKeyframe(1, duration: 0.6, timingCurve: .easeOut)
                        }
                    }
            }
            pop
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var pop: some View {
        // The 🍻's size before it pops in.
        let small: CGFloat = reduceMotion ? 2 : 0.8
        return Text(PhotoDoubleTap.reaction.emoji)
            .dsText(.display)
            .dynamicTypeSize(.large)
            .shadow(color: .black.opacity(0.35), radius: DSSpacing.s, y: DSSpacing.xxs)
            .keyframeAnimator(initialValue: Frame(scale: small, opacity: 0),
                              trigger: trigger) { content, frame in
                content
                    .scaleEffect(frame.scale)
                    .opacity(frame.opacity)
            } keyframes: { current in
                KeyframeTrack(\.scale) {
                    // The last pop left it big: out of sight it starts small again, and one still
                    // showing goes on from where it is.
                    MoveKeyframe(current.opacity > 0 ? current.scale : small)
                    SpringKeyframe(reduceMotion ? 2 : 2.3, duration: 0.25, spring: .bouncy)
                    SpringKeyframe(2, duration: 0.2)
                    LinearKeyframe(2, duration: 0.35)
                    LinearKeyframe(reduceMotion ? 2 : 1.84, duration: 0.25)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1, duration: 0.1)
                    LinearKeyframe(1, duration: 0.65)
                    LinearKeyframe(0, duration: 0.3)
                }
            }
    }
}
