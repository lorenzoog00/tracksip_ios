import SwiftUI
import UIKit

/// A post's photos: the big one with the small one inset in a top corner (tap the inset to
/// swap the two, drag it sideways to the other corner), held to see the big one whole,
/// pinched to grow it over the feed, double tapped to react, the stamp bottom-left. Swaps,
/// moves and holds are this viewer's own and never saved. One element for VoiceOver, with an
/// action for each of those.
struct PostPhoto: View {
    let post: PhotoPost
    /// What VoiceOver says for it: whose, the stamp and when.
    let accessibilityText: String
    /// Changes with each double tap: the 🍻 pops on the photo.
    let pop: Int
    let onDoubleTap: () -> Void
    /// A pinch began (true) or ended (false).
    let onZoom: (Bool) -> Void
    /// The earlier photos of the same night, newest first: stacked in the other top corner.
    var earlier: [PhotoPost] = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @Environment(\.socialServices) private var services
    @State private var swapped = false
    /// The big photo is held: the small one fades out once the press has lasted.
    @State private var holding = false
    @State private var wholeForVoiceOver = false
    @AccessibilityFocusState private var focused: Bool
    @State private var corner: PostInsetCorner = .topLeading
    @GestureState(reset: PostInsetDrag.reset) private var drag: PostInsetDrag? = nil
    /// How the last drag on the inset began, for its end, when `drag` is already clear.
    @State private var lastDrag: PostInsetDragStart?
    /// A sideways drag on the inset hasn't let go: the lift that ends it isn't a tap.
    @State private var dragBlocksTap = false
    @State private var dragEndedAt: Date?
    @State private var pinchHides = false
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.35, dampingFraction: 0.82)))
    private var pinch: PhotoPinch? = nil
    /// Reloads asked for per photo, and the photos that couldn't load.
    @State private var reloads: [URL: Int] = [:]
    @State private var failed: Set<URL> = []

    private var insetHidden: Bool {
        PostWholePhoto.hidesInset(hasInset: post.insetURL != nil, held: holding,
                                  voiceOver: wholeForVoiceOver, pinching: pinchHides)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
        // The earlier photos sit in the top corner the small photo isn't in.
        let stackOnLeft = post.insetURL != nil && corner == .topTrailing
        let stackAlignment: Alignment = stackOnLeft ? .topLeading : .topTrailing
        Color.clear
            .aspectRatio(3 / 4, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay { GeometryReader { layers(in: $0.size) } }
            .overlay(alignment: .bottomLeading) {
                PostStamp(stamp: PhotoStamp(post))
                    .padding(DSSpacing.s)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: stackAlignment) {
                if !earlier.isEmpty {
                    EarlierPhotosStack(posts: earlier)
                        .padding(DSSpacing.s)
                        .padding(stackOnLeft ? .leading : .trailing, DSSpacing.xs)
                        .allowsHitTesting(false)
                        .opacity(insetHidden ? 0 : 1)
                }
            }
            .overlay { ReactionPop(trigger: pop, reduceMotion: reduceMotion) }
            .clipShape(shape)
            .contentShape(shape)
            // The hold is each photo's own, under this: a tap lifts before the hold shows,
            // so a double tap reacts and never hides the small photo.
            .onTapGesture(count: 2, perform: onDoubleTap)
            .simultaneousGesture(pinchGesture)
            .scaleEffect(pinch?.scale ?? 1, anchor: pinch?.anchor ?? .center)
            .shadow(color: .black.opacity(pinch == nil ? 0 : 0.45), radius: pinch == nil ? 0 : DSSpacing.l,
                    y: pinch == nil ? 0 : DSSpacing.xs)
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
            .accessibilityLabel(failed.isEmpty ? accessibilityText : accessibilityText + ", photo didn't load")
            .accessibilityAddTraits(.isImage)
            .accessibilityActions { voiceOverActions }
            .accessibilityFocused($focused)
            .onChange(of: focused) { _, focused in
                if !focused, wholeForVoiceOver { wholeForVoiceOver = false }
            }
            .onChange(of: pinch == nil) { _, ended in
                onZoom(!ended)
                fade { pinchHides = !ended }
            }
            // Notification Center, a call or the app leaving takes the touch.
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { holding = false }
            }
            .onDisappear {
                dragBlocksTap = false
                holding = false
                wholeForVoiceOver = false
                onZoom(false)
            }
    }

    // MARK: - Layers

    /// Both photos stay loaded and trade frames on a swap, so neither reloads. Placed by
    /// `DualCaptureLayout`, like the camera, or mirrored into the top-right corner.
    private func layers(in size: CGSize) -> some View {
        let full = CGRect(origin: .zero, size: size)
        let topLeft = DualCaptureLayout.insetRect(in: size)
        let inset = corner.rect(from: topLeft, in: size).offsetBy(dx: drag?.offset ?? 0, dy: 0)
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
                // Over the inset, whichever photo it holds: a tap swaps, a sideways drag moves it.
                Button(action: tapInset) {
                    Color.clear
                        .frame(width: inset.width, height: inset.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(dragGesture(from: topLeft, in: size))
                .onChange(of: drag == nil) { _, cleared in
                    // Also when the system cut the drag off and its end never ran.
                    if cleared, dragBlocksTap { releaseDrag() }
                }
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
        let shape = RoundedRectangle(cornerRadius: small ? radius : DSRadius.card, style: .continuous)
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
        let wait = Animation.easeOut(duration: reduceMotion ? 0 : PostWholePhoto.fade)
            .delay(PostWholePhoto.minimumPressSeconds)
        withAnimation(wait) { holding = true }
    }

    /// The big photo shrinks into the inset while the inset grows to fill the frame.
    private func swap() {
        services.haptic(.selection)
        if reduceMotion {
            swapped.toggle()
        } else {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { swapped.toggle() }
        }
    }

    /// A tap on the inset swaps; the lift that ends a drag of it doesn't.
    private func tapInset() {
        if dragBlocksTap { return }
        if let ended = dragEndedAt, Date().timeIntervalSince(ended) < 0.5 { return }
        swap()
    }

    private func releaseDrag() {
        dragBlocksTap = false
        dragEndedAt = Date()
    }

    /// Sideways, the inset follows the finger between the two top corners and settles in the
    /// one it is heading for; up or down, the feed scrolls. Measured on the screen, since the
    /// inset moves under the finger.
    private func dragGesture(from topLeft: CGRect, in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($drag) { value, drag, _ in
                if drag == nil {
                    drag = PostInsetDrag(firstMove: value.translation, reduceMotion: reduceMotion)
                }
                guard drag?.sideways == true else { return }
                drag?.offset = corner.dragOffset(value.translation.width, from: topLeft, in: size)
            }
            .onChanged { value in
                guard lastDrag?.location != value.startLocation else { return }
                let sideways = PostInsetCorner.isSideways(value.translation)
                lastDrag = PostInsetDragStart(location: value.startLocation, sideways: sideways)
                if sideways { dragBlocksTap = true }
            }
            .onEnded { value in
                guard let start = lastDrag, start.location == value.startLocation, start.sideways else { return }
                releaseDrag()
                settle(in: corner.settled(projectedX: value.predictedEndTranslation.width, from: topLeft, in: size))
            }
    }

    /// The inset into `corner`, with a light tick when it changes corner.
    private func settle(in corner: PostInsetCorner) {
        if corner != self.corner { services.haptic(.selection) }
        if reduceMotion {
            self.corner = corner
        } else {
            withAnimation(PostInsetDrag.settle) { self.corner = corner }
        }
    }

    /// The small photo fades out or back in; at once under Reduce Motion.
    private func fade(_ change: () -> Void) {
        if reduceMotion {
            change()
        } else {
            withAnimation(.easeOut(duration: PostWholePhoto.fade), change)
        }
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
            Button("Move small photo") { settle(in: corner.opposite) }
        }
        if !failed.isEmpty {
            Button("Reload photo") {
                for url in failed { reloads[url, default: 0] &+= 1 }
            }
        }
    }
}

extension PhotoStamp {
    /// What a post says about its drink.
    nonisolated init(_ post: PhotoPost) {
        self.init(drinkName: post.drinkName, drinkIcon: post.drinkIcon, drinkNumber: post.drinkNumber, bac: post.bac)
    }
}

// MARK: - The stamp

/// The stamp on a post, bottom-left on a dark frosted chip, the BAC in its stage colour:
/// as the camera showed it before the shot.
struct PhotoStampChip: View {
    let stamp: PhotoStamp

    var body: some View {
        HStack(spacing: DSSpacing.xxs) {
            if let glyph = stamp.glyph {
                Text(glyph)
                    .dsText(.footnote)
            }
            PhotoStampLabel(stamp: stamp, font: .footnote.weight(.medium))
        }
        .padding(.horizontal, DSSpacing.s)
        .padding(.vertical, DSSpacing.xxs)
        .background {
            let shape = RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(Color.black.opacity(0.25))
            }
        }
        .environment(\.colorScheme, .dark)
        // The photo's own label says it.
        .accessibilityHidden(true)
    }
}

/// A stamp's words, its BAC in the stage colour. When the line doesn't fit, the BAC moves to
/// a line of its own and only the drink name is cut: the BAC is never shrunk or cut.
struct PhotoStampLabel: View {
    let stamp: PhotoStamp
    let font: Font

    var body: some View {
        let parts = stamp.parts
        ViewThatFits(in: .horizontal) {
            Text(NightCameraView.stampText(stamp))
                .lineLimit(1)
            VStack(alignment: .leading, spacing: DSSpacing.xxs / 2) {
                HStack(spacing: 0) {
                    Text(parts.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(parts.count)
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle(DSColor.textPrimary)
                if let bac = stamp.bac, let bacText = parts.bac {
                    Text(bacText)
                        .foregroundStyle(IntoxicationStage.stage(for: bac).color)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .font(font)
        .monospacedDigit()
    }
}

/// The drinks-and-BAC stamp on a posted photo. One view, so its design is swapped in one
/// place: today's chip until the new stamp is chosen.
struct PostStamp: View {
    let stamp: PhotoStamp

    var body: some View {
        PhotoStampChip(stamp: stamp)
    }
}

/// A post's big photo at a small size, loaded like the feed's.
struct PostPhotoThumb: View {
    let post: PhotoPost
    let width: CGFloat

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        PostPhotoImage(source: post.feedMain, preview: post.preview,
                       pixels: FeedPhotoLoader.pixels(forWidth: width, scale: displayScale), small: true,
                       reload: 0, onRetry: {}, onFailedChange: { _ in })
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.socialServices) private var services
    /// The photo as loaded here, and for which key: one that lands after the size changed
    /// never shows.
    @State private var loaded: Loaded?
    @State private var failed = false

    private struct Loaded {
        let key: String
        let image: UIImage
    }

    private var key: String { FeedPhotoLoader.key(source.url, pixels: pixels) }

    private var photo: UIImage? {
        if let loaded, loaded.key == key { return loaded.image }
        return services.cachedPhoto(source, pixels)
    }

    var body: some View {
        let photo = self.photo
        let blurred = photo == nil ? preview.flatMap { services.preview($0, source.postedURL) } : nil
        ZStack {
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                if let blurred {
                    Image(uiImage: blurred)
                        .resizable()
                        .scaledToFill()
                }
                if failed {
                    failure
                        .onAppear { onFailedChange(true) }
                        .onDisappear { onFailedChange(false) }
                } else if blurred == nil {
                    SkeletonSweepBand()
                }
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
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                loaded = Loaded(key: key, image: image)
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
        Text(PhotoDoubleTap.reaction.emoji)
            .dsText(.display)
            .dynamicTypeSize(.large)
            .shadow(color: .black.opacity(0.35), radius: DSSpacing.s, y: DSSpacing.xxs)
            .keyframeAnimator(initialValue: Frame(scale: reduceMotion ? 2 : 0.8, opacity: 0),
                              trigger: trigger) { content, frame in
                content
                    .scaleEffect(frame.scale)
                    .opacity(frame.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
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
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
