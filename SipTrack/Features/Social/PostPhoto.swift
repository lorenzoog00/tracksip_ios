import SwiftUI
import UIKit

/// A post's photos, like BeReal: the big one with the small one inset in a corner (tap the
/// inset to swap the two, drag it anywhere and it settles in the nearest corner), held to see
/// the big one whole, pinched to grow it over the feed (the inset steps aside meanwhile),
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
    /// The photo grew over the feed (true), or is back in its place (false).
    let onZoom: (Bool) -> Void
    /// Where this photo is among its night's, in the card's pager; nil when it is the only one.
    var pager: PhotoPager? = nil
    /// Where the small photo sits until it is dragged: top-left, where the camera put it.
    var initialCorner = PostInsetCorner.topLeading

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @Environment(\.socialServices) private var services
    @State private var swapped = false
    /// The big photo is held: the small one fades out once the press has lasted.
    @State private var holding = false
    @State private var wholeForVoiceOver = false
    @AccessibilityFocusState private var focused: Bool
    @State private var movedCorner: PostInsetCorner?
    private var corner: PostInsetCorner { movedCorner ?? initialCorner }
    @GestureState(reset: PostInsetDrag.reset) private var drag: PostInsetDrag? = nil
    /// The lift that ends a drag of the inset isn't a tap.
    @State private var dragEndedAt: Date?
    /// A pinch ran during this drag of the inset: its finger isn't moving the photo.
    @State private var dragSawPinch = false
    @State private var pinchHides = false
    @GestureState(resetTransaction: Transaction(animation: DSMotion.settle))
    private var pinch: PhotoPinch? = nil
    /// A pinch has made the photo bigger: one inward never does.
    private var grown: Bool { (pinch?.scale ?? 1) > 1 }
    /// Casting its shadow, from `grown` until it has sprung back.
    @State private var lifted = false
    /// Reloads asked for per photo, and the photos that couldn't load.
    @State private var reloads: [URL: Int] = [:]
    @State private var failed: Set<URL> = []

    private var insetHidden: Bool {
        PostWholePhoto.hidesInset(hasInset: post.insetURL != nil, held: holding,
                                  voiceOver: wholeForVoiceOver, pinching: pinchHides)
    }

    var body: some View {
        let shape = PostStamp.photoShape
        let lift = PhotoPinch.lift(for: pinch?.scale ?? 1)
        Color.clear
            .aspectRatio(3 / 4, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay { GeometryReader { layers(in: $0.size) } }
            .overlay { ReactionPop(trigger: pop, reduceMotion: reduceMotion) }
            .clipShape(shape)
            .contentShape(shape)
            // The hold is each photo's own, under this: a tap lifts before the hold shows,
            // so a double tap reacts and never hides the small photo.
            .onTapGesture(count: 2, perform: onDoubleTap)
            .simultaneousGesture(pinchGesture)
            .scaleEffect(pinch?.scale ?? 1, anchor: pinch?.anchor ?? .center)
            .shadow(color: .black.opacity(lifted ? 0.45 : 0), radius: DSSpacing.l * lift, y: DSSpacing.xs * lift)
            // The rest of the feed dims behind a pinched photo, deeper as it grows.
            .background {
                if let pinch {
                    Color.black
                        .opacity(PhotoPinch.dim(for: pinch.scale))
                        .frame(width: 6000, height: 6000)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(failed.isEmpty ? accessibilityText : String(localized: "\(accessibilityText), photo didn't load"))
            .accessibilityValue(pager.map { String(localized: "Photo \($0.index + 1) of \($0.count)") } ?? "")
            .accessibilityAddTraits(.isImage)
            .accessibilityActions { voiceOverActions }
            .accessibilityFocused($focused)
            .onChange(of: focused) { _, focused in
                if !focused, wholeForVoiceOver { wholeForVoiceOver = false }
            }
            // Let go of, it stays over the feed until it has sprung back: any sooner and the
            // next post would draw over it while it is still big.
            .onChange(of: grown) { _, up in
                fade { pinchHides = up }
                if up {
                    lifted = true
                    onZoom(true)
                } else {
                    withAnimation(DSMotion.settle) { lifted = false } completion: {
                        if !grown { onZoom(false) }
                    }
                }
            }
            // Notification Center, a call or the app leaving takes the touch.
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { holding = false }
            }
            .onDisappear {
                holding = false
                wholeForVoiceOver = false
                onZoom(false)
            }
    }

    // MARK: - Layers

    /// Both photos stay loaded and trade frames on a swap, so neither reloads. Placed by
    /// `DualCaptureLayout`, like the camera, or mirrored into another corner.
    private func layers(in size: CGSize) -> some View {
        let full = CGRect(origin: .zero, size: size)
        let topLeft = DualCaptureLayout.insetRect(in: size)
        let moved = drag?.offset ?? .zero
        let inset = corner.rect(from: topLeft, in: size).offsetBy(dx: moved.width, dy: moved.height)
        let scale = DualCaptureLayout.scale(for: size)
        let edge = DualCaptureLayout.borderWidth * scale
        let insetRadius = DualCaptureLayout.cornerRadius * scale
        let pixels = FeedPhotoLoader.pixels(forWidth: size.width, scale: displayScale)
        let small = post.feedInset
        let mainIsSmall = small != nil && swapped
        return ZStack(alignment: .topLeading) {
            layer(post.feedMain, preview: post.preview, pixels: pixels, frame: mainIsSmall ? inset : full,
                  small: mainIsSmall, radius: insetRadius, edge: edge)
            if let small {
                layer(small, preview: nil, pixels: pixels, frame: swapped ? full : inset,
                      small: !swapped, radius: insetRadius, edge: edge)
                // Over the inset, whichever photo it holds: a tap swaps, a drag moves it. A
                // drag that starts here moves the photo, not the feed or the night's pages.
                Color.clear
                    .frame(width: inset.width, height: inset.height)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: tapInset)
                    .gesture(dragGesture(from: topLeft, in: size))
                    .allowsHitTesting(!insetHidden)
                .offset(x: inset.minX, y: inset.minY)
                .zIndex(2)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// One of the two photos. Pressing the big one holds it; any lift lets go.
    private func layer(_ source: FeedPhotoSource, preview: Data?, pixels: CGSize, frame rect: CGRect,
                       small: Bool, radius: CGFloat, edge: CGFloat) -> some View {
        // The big one is cut by the post's own shape, square at the bottom where the stamp joins.
        let shape = RoundedRectangle(cornerRadius: small ? radius : .zero, style: .continuous)
        let url = source.url
        return PostPhotoImage(source: source, preview: preview, pixels: pixels, small: small,
                              reload: reloads[url] ?? 0,
                              onRetry: { reloads[url, default: 0] &+= 1 },
                              onFailedChange: { didFail in
                                  if didFail { _ = failed.insert(url) } else { _ = failed.remove(url) }
                              })
            .frame(width: rect.width, height: rect.height)
            .clipShape(shape)
            .overlay { shape.strokeBorder(DSColor.textPrimary, lineWidth: small ? edge : 0) }
            .contentShape(shape)
            .onLongPressGesture(minimumDuration: .infinity, maximumDistance: 10, perform: {},
                                onPressingChanged: { pressing in
                if !small || !pressing { press(pressing) }
            })
            .opacity(small && insetHidden ? 0 : 1)
            .offset(x: rect.minX, y: rect.minY)
            .zIndex(small ? 1 : 0)
    }

    // MARK: - Gestures

    /// Two fingers grow the photo about where they first came down.
    private var pinchGesture: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .updating($pinch) { value, pinch, _ in
                pinch = PhotoPinch(scale: PhotoPinch.scale(for: value.magnification), anchor: value.startAnchor)
            }
    }

    /// The finger down on the big photo: the small one fades out once the press has lasted
    /// `PostWholePhoto.minimumPress` (the fade waits that long, so a tap that lifts sooner
    /// never shows it), and comes back at the lift.
    private func press(_ pressing: Bool) {
        guard pressing, post.insetURL != nil else {
            if holding { fade { holding = false } }
            return
        }
        let wait = Animation.easeOut(duration: PostWholePhoto.fade)
            .delay(PostWholePhoto.minimumPressSeconds)
        withAnimation(wait) { holding = true }
    }

    /// The big photo shrinks into the inset while the inset grows to fill the frame.
    private func swap() {
        services.haptic(.selection)
        withAnimation(reduceMotion ? nil : DSMotion.travel) { swapped.toggle() }
    }

    /// A tap on the inset swaps; the lift that ends a drag of it doesn't.
    private func tapInset() {
        if let ended = dragEndedAt, Date().timeIntervalSince(ended) < 0.5 { return }
        swap()
    }

    /// The inset follows the finger anywhere on the big photo and settles in the corner it is
    /// heading for. Measured on the screen, since the inset moves under the finger.
    private func dragGesture(from topLeft: CGRect, in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($drag) { value, drag, _ in
                if drag == nil { drag = PostInsetDrag(reduceMotion: reduceMotion) }
                // A pinch that began with a finger on the inset grows the photo; the inset stays.
                guard pinch == nil else { return }
                drag?.offset = corner.dragOffset(value.translation, from: topLeft, in: size)
            }
            .onChanged { _ in
                if pinch != nil, !dragSawPinch { dragSawPinch = true }
            }
            .onEnded { value in
                dragEndedAt = Date()
                defer { dragSawPinch = false }
                guard !dragSawPinch, pinch == nil else { return }
                settle(in: corner.settled(projected: value.predictedEndTranslation, from: topLeft, in: size))
            }
    }

    /// The inset into `corner`, with a light tick when it changes corner.
    private func settle(in corner: PostInsetCorner) {
        if corner != self.corner { services.haptic(.selection) }
        withAnimation(reduceMotion ? nil : PostInsetDrag.settle) { movedCorner = corner }
    }

    /// VoiceOver's move: the next corner round, said aloud, since nothing else tells where it went.
    private func moveForVoiceOver() {
        let corner = self.corner.next
        settle(in: corner)
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Small photo \(corner.spokenName)"))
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
