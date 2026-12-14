import SwiftUI
import UIKit
import Combine
import CoreGraphics
import ImageIO

// MARK: - Status

/// The status in a post's header: "● Live · 4m" while the poster's night is still on,
/// otherwise "3h ago"; under a minute "just now" either way. The time is the photo's age,
/// in whole minutes, then whole hours.
nonisolated enum PostStatusLabel {
    static func text(takenAt: Date, nightIsLive: Bool, now: Date) -> String {
        let minutes = FriendNightFormat.wholeMinutes(now.timeIntervalSince(takenAt))
        let age: String
        if minutes < 1 {
            age = "just now"
        } else if minutes < 60 {
            age = "\(minutes)m"
        } else {
            age = "\(minutes / 60)h"
        }
        if nightIsLive { return "● Live · \(age)" }
        return minutes < 1 ? age : "\(age) ago"
    }

    /// The live `text` without its dot ("Live · 4m"), for a header that draws the app's
    /// breathing `LiveDot` in front of it instead.
    static func liveText(takenAt: Date, now: Date) -> String {
        String(text(takenAt: takenAt, nightIsLive: true, now: now).dropFirst("● ".count))
    }

    /// The same for VoiceOver, which reads "4m" letter by letter: "live, 4 minutes ago",
    /// "3 hours ago", "just now".
    static func spokenText(takenAt: Date, nightIsLive: Bool, now: Date) -> String {
        let minutes = FriendNightFormat.wholeMinutes(now.timeIntervalSince(takenAt))
        let age: String
        if minutes < 1 {
            age = "just now"
        } else if minutes < 60 {
            age = minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago"
        } else {
            let hours = minutes / 60
            age = hours == 1 ? "1 hour ago" : "\(hours) hours ago"
        }
        return nightIsLive ? "live, \(age)" : age
    }
}

/// A double tap on a photo: the default reaction, with a haptic, a pulse on its pill in the
/// reaction bar, and a big 🍻 that pops on the photo and fades (`ReactionPop`; the owner's
/// call on 2026-11-30, over the earlier "no overlay" rule). Never named after a toast.
nonisolated enum PhotoDoubleTap {
    static let reaction: Reaction = .beer
    /// The VoiceOver action that does the same.
    static let actionName = "React"
}

/// Pinching a post's photo: it grows under the fingers above the rest of the feed, which
/// dims, and springs back on release. No double-tap zoom: a double tap reacts.
nonisolated struct PhotoPinch: Equatable {
    var scale: CGFloat
    var anchor: UnitPoint

    static let maxScale: CGFloat = 4

    /// Never smaller than the photo, never past `maxScale`.
    static func scale(for magnification: CGFloat) -> CGFloat {
        min(max(magnification, 1), maxScale)
    }

    /// How dark the feed around it goes: deeper as the photo grows, at most 0.75.
    static func dim(for scale: CGFloat) -> Double {
        min(0.75, max(0, Double(scale - 1) * 1.5))
    }
}

/// Which post's photo is being pinched, for the feed around it: that post draws above the
/// others and the feed stops scrolling.
final class PhotoZoom: ObservableObject {
    static let shared = PhotoZoom()

    @Published private(set) var postId: String?

    func set(_ id: String, zooming: Bool) {
        if zooming {
            if postId != id { postId = id }
        } else if postId == id {
            postId = nil
        }
    }
}

/// Holding a post's big photo shows it whole: the small photo fades out once the finger has
/// been down `minimumPress`, and comes back the moment it lifts (or the feed takes the touch
/// to scroll, or the system does). VoiceOver's action does the same until the photo loses
/// focus or the action runs again. Each viewer's own, like a swap.
nonisolated enum PostWholePhoto {
    static let minimumPress: Duration = .milliseconds(250)
    /// The small photo's fade out and back; none under Reduce Motion.
    static let fade: TimeInterval = 0.15

    /// Whether the small photo is out of sight: the big one held or pinched, or VoiceOver
    /// showing it whole. Never on a post without a small photo.
    static func hidesInset(hasInset: Bool, held: Bool, voiceOver: Bool, pinching: Bool = false) -> Bool {
        hasInset && (held || voiceOver || pinching)
    }

    /// VoiceOver's action, named for what it does next.
    static func actionName(showingWhole: Bool) -> String {
        showingWhole ? "Show both photos" : "Show whole photo"
    }
}

/// Which top corner of a post the small photo sits in. It starts top-left, where the camera
/// put it (`DualCaptureLayout`); dragged sideways it follows the finger, held between the
/// two corners, and settles in the one its middle is heading for.
nonisolated enum PostInsetCorner: Equatable {
    case topLeading
    case topTrailing

    var opposite: PostInsetCorner {
        self == .topLeading ? .topTrailing : .topLeading
    }

    /// The small photo's frame here: `topLeft` (`DualCaptureLayout.insetRect`), or its mirror
    /// image in the top right, as far in from that edge.
    func rect(from topLeft: CGRect, in size: CGSize) -> CGRect {
        switch self {
        case .topLeading:
            return topLeft
        case .topTrailing:
            return CGRect(x: size.width - topLeft.maxX, y: topLeft.minY,
                          width: topLeft.width, height: topLeft.height)
        }
    }

    /// How far a sideways drag of `translationX` moves the small photo from this corner:
    /// with the finger, but never past the other corner nor back past this one.
    func dragOffset(_ translationX: CGFloat, from topLeft: CGRect, in size: CGSize) -> CGFloat {
        let travel = max(0, size.width - topLeft.maxX - topLeft.minX)
        switch self {
        case .topLeading:
            return min(max(translationX, 0), travel)
        case .topTrailing:
            return min(max(translationX, -travel), 0)
        }
    }

    /// Where the small photo settles once a drag ends: the corner on the side its middle is
    /// heading for. `projectedX` is where the drag was going (its predicted end), so a flick
    /// carries it across.
    func settled(projectedX: CGFloat, from topLeft: CGRect, in size: CGSize) -> PostInsetCorner {
        let middle = rect(from: topLeft, in: size).midX + projectedX
        return middle > size.width / 2 ? .topTrailing : .topLeading
    }

    /// A drag that has just started moves the small photo only when it runs more sideways
    /// than up or down; anything steeper is the feed scrolling.
    static func isSideways(_ translation: CGSize) -> Bool {
        abs(translation.width) > abs(translation.height)
    }
}

/// A drag on a post's small photo while it lasts: whether it runs sideways, moving the photo
/// (its first move decides), and how far it has. Kept in `@GestureState`, which SwiftUI
/// clears the moment the drag ends or the system cuts it off (Notification Center pulled
/// down, a call, the app leaving), so the photo is never left between corners.
nonisolated struct PostInsetDrag: Equatable {
    var sideways: Bool
    var offset: CGFloat = 0
    /// Reduce Motion was on: cleared, the photo goes straight back instead of springing.
    var reduceMotion: Bool

    /// A drag's first move.
    init(firstMove translation: CGSize, reduceMotion: Bool) {
        sideways = PostInsetCorner.isSideways(translation)
        self.reduceMotion = reduceMotion
    }

    /// Cleared, the photo springs back to its corner (or on to the other one, where the
    /// drag's end sends it at the same moment): only after a drag that moved it, and never
    /// under Reduce Motion.
    var springsBack: Bool { sideways && !reduceMotion }

    /// How the small photo settles into a corner.
    static var settle: Animation { .spring(response: 0.35, dampingFraction: 0.78) }

    /// The transaction SwiftUI clears a drag in.
    static func reset(_ drag: PostInsetDrag?, _ transaction: inout Transaction) {
        if drag?.springsBack == true { transaction.animation = settle }
    }
}

/// How a drag on a post's small photo began: where the finger went down, which tells one drag
/// from the next, and whether its first move ran sideways.
nonisolated struct PostInsetDragStart: Equatable {
    var location: CGPoint
    var sideways: Bool
}

// MARK: - Post

/// One photo on the hub: who posted it and how long ago (green "● Live" while their night
/// is on; tap it for the night), the big photo with the small one inset top-left (tap the
/// inset to swap the two, drag it sideways to move it to the other top corner; hold the big
/// photo to see it whole; double tap the photo to react), the stamp, reactions and
/// comments, and ⋯ (Delete on mine; Report and Block on a friend's). Swaps, moves and holds
/// are this viewer's own and never saved.
struct PhotoPostCard: View {
    let item: PhotoFeedItem
    let now: Date
    let onOpenThread: () -> Void
    /// Opens the poster's night, from "● Live".
    let onOpenNight: () -> Void
    /// nil on my own posts: there is no profile of mine to open from here.
    let onOpenProfile: (() -> Void)?
    /// Mine: "Delete photo" (the caller confirms).
    let onDelete: () -> Void
    /// A friend's: "Report photo" and "Block @user".
    let onReport: () -> Void
    let onBlock: () -> Void

    @EnvironmentObject private var friends: FriendsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    /// For the pixels the photos are decoded at (`FeedPhotoLoader.pixels`).
    @Environment(\.displayScale) private var displayScale
    @ObservedObject private var store: NightThreadStore
    /// The store this card holds while on screen, so its listeners stop once the card
    /// (and the comment sheet) is gone.
    @State private var heldStore: NightThreadStore?
    /// The posted small photo fills the frame and the big one is the inset.
    @State private var swapped = false
    /// The big photo has been held `PostWholePhoto.minimumPress`: the small one is faded out.
    @State private var holdingBigPhoto = false
    /// Waits out the minimum press on the big photo.
    @State private var holdTask: Task<Void, Never>?
    /// VoiceOver's "Show whole photo" is on.
    @State private var wholePhotoForVoiceOver = false
    /// VoiceOver is on the photo; "Show whole photo" ends when it moves on.
    @AccessibilityFocusState private var photoFocused: Bool
    /// Which top corner the inset sits in.
    @State private var insetCorner: PostInsetCorner = .topLeading
    /// The drag on the inset under way, if any: cleared by SwiftUI when it ends or is cut off.
    @GestureState(reset: PostInsetDrag.reset) private var insetDrag: PostInsetDrag? = nil
    /// How the last drag on the inset began, for its end, when `insetDrag` is already clear.
    @State private var lastInsetDrag: PostInsetDragStart?
    /// A sideways drag on the inset hasn't let go: the lift that ends it isn't a tap, whether
    /// it reaches the tap before or after the drag's end.
    @State private var insetDragBlocksTap = false
    /// When a sideways drag on the inset last let go, so the lift that ends it isn't taken
    /// for a tap.
    @State private var insetDragEndedAt: Date?
    /// The last double tap, which pulses its reaction's pill and pops it on the photo.
    @State private var reactionBump: ReactionBump?
    /// A pinch is under way: the small photo fades out until it ends.
    @State private var pinchHidesInset = false
    /// The pinch under way on the photo; springs back to nothing when it ends.
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.35, dampingFraction: 0.82)))
    private var pinch: PhotoPinch? = nil
    /// Reloads asked for per photo ("Tap to retry", or VoiceOver's "Reload photo").
    @State private var reloads: [URL: Int] = [:]
    /// The photos that couldn't load, so VoiceOver can say so and offer a reload.
    @State private var failedPhotos: Set<URL> = []

    /// The posts' corners.
    static let photoRadius: CGFloat = 22
    static let avatarSize: CGFloat = 30
    /// How far the stacked name's and status's tap areas reach past their words, away from
    /// each other, at accessibility text sizes: with the 1 pt each takes of the gap between
    /// them, 44 pt even at the smallest of those sizes (a status line of about 26 pt, a
    /// name of about 30).
    /// Below, the 6 pt gap plus 12 pt of the photo's top, which stays clear of the inset
    /// 16 pt (scaled) in; above, into the 20 to 28 pt the hub leaves above a post.
    static let stackedReach: CGFloat = 18

    init(item: PhotoFeedItem, now: Date,
         onOpenThread: @escaping () -> Void, onOpenNight: @escaping () -> Void,
         onOpenProfile: (() -> Void)?, onDelete: @escaping () -> Void,
         onReport: @escaping () -> Void, onBlock: @escaping () -> Void) {
        self.item = item
        self.now = now
        self.onOpenThread = onOpenThread
        self.onOpenNight = onOpenNight
        self.onOpenProfile = onOpenProfile
        self.onDelete = onDelete
        self.onReport = onReport
        self.onBlock = onBlock
        // The photo's own thread, shared with its comment sheet through the store cache.
        let myUid = FirebaseManager.shared.currentUserId() ?? ""
        _store = ObservedObject(wrappedValue: NightThreadStore.store(for: item.threadKey, myUid: myUid))
    }

    private var stamp: PhotoStamp {
        PhotoStamp(drinkName: item.post.drinkName, drinkIcon: item.post.drinkIcon,
                   drinkNumber: item.post.drinkNumber, bac: item.post.bac)
    }

    var body: some View {
        let live = item.night.isLive(now: now)
        VStack(alignment: .leading, spacing: 6) {
            header(live: live)
                // Over the photo, so the status's tap area reaching past the photo's top
                // edge at accessibility text sizes (`Self.stackedReach`) takes the tap.
                .zIndex(1)
            photo(live: live)
                // Pinched, above the header and the reactions too.
                .zIndex(pinch == nil ? 0 : 2)
            footer
                // 44 pt hit targets inside, 32 pt visuals: keep the visual rhythm.
                .padding(.vertical, -4)
                .zIndex(1)
            if let latestComment {
                LatestCommentRow(comment: latestComment, now: now, action: openThread)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: latestComment?.id)
        .onAppear {
            holdStore()
        }
        .onDisappear {
            releaseStore()
            // A drag cut off without ending never leaves the inset's tap blocked (SwiftUI
            // puts the inset back itself), and a hold or VoiceOver's whole photo never
            // leaves it hidden.
            insetDragBlocksTap = false
            endBigPhotoHold()
            wholePhotoForVoiceOver = false
            PhotoZoom.shared.set(item.id, zooming: false)
        }
        .onChange(of: pinch == nil) { _, ended in
            PhotoZoom.shared.set(item.id, zooming: !ended)
            if !ended { ReactionPickerFocus.dismiss(reduceMotion: reduceMotion) }
            // The big photo alone while it's pinched, faded like a hold.
            fadeInset { pinchHidesInset = !ended }
        }
        .onChange(of: store.key) { _, _ in holdStore() }
        .onChange(of: scenePhase) { _, phase in
            // Notification Center, a call or the app leaving takes the touch: a hold it cut
            // off never leaves the inset hidden.
            if phase != .active { endBigPhotoHold() }
        }
    }

    /// The newest comment on the photo from someone I haven't blocked.
    private var latestComment: ThreadComment? {
        let blocked = friends.blockedUidSet
        return store.summary.latest.last { !blocked.contains($0.uid) }
    }

    /// Listens to the photo's thread while the card is on screen. Held rather than
    /// started: a long feed then listens only for the cards on screen, not every card it
    /// has shown. What the store last heard stays on it, so a card scrolled back to shows
    /// its reactions at once while the listeners catch up.
    private func holdStore() {
        if let me = friends.myProfile?.username, !me.isEmpty { store.myUsername = me }
        guard heldStore !== store else { return }
        heldStore?.release()
        store.hold()
        heldStore = store
    }

    private func releaseStore() {
        heldStore?.release()
        heldStore = nil
    }

    // MARK: Taps

    /// With a reaction picker open anywhere, a tap only closes it.
    private func openNight() {
        if ReactionPickerFocus.shared.isOpen {
            ReactionPickerFocus.dismiss(reduceMotion: reduceMotion)
        } else {
            onOpenNight()
        }
    }

    private func openProfile() {
        if ReactionPickerFocus.shared.isOpen {
            ReactionPickerFocus.dismiss(reduceMotion: reduceMotion)
        } else {
            onOpenProfile?()
        }
    }

    private func openThread() {
        ReactionPickerFocus.dismiss(reduceMotion: reduceMotion)
        onOpenThread()
    }

    /// Double tap: the default reaction (never taking it back), a light tap, and a pulse
    /// on its pill below the photo.
    private func doubleTapReact() {
        ReactionPickerFocus.dismiss(reduceMotion: reduceMotion)
        Haptics.shared.play(.light)
        let reaction = PhotoDoubleTap.reaction
        if store.myReaction != reaction {
            Task { await store.react(reaction) }
        }
        let next = (reactionBump?.id ?? 0) &+ 1
        reactionBump = ReactionBump(reaction: reaction, id: next)
    }

    /// Loads a photo again.
    private func reload(_ url: URL) {
        reloads[url, default: 0] &+= 1
    }

    /// Every photo of this post that couldn't load, loaded again (VoiceOver's action).
    private func reloadFailed() {
        for url in failedPhotos {
            reload(url)
        }
    }

    private func setFailed(_ url: URL, _ failed: Bool) {
        if failed {
            failedPhotos.insert(url)
        } else {
            failedPhotos.remove(url)
        }
    }

    /// The big photo shrinks into the inset while the inset grows to fill the frame;
    /// straight across under Reduce Motion.
    private func swap() {
        ReactionPickerFocus.dismiss(reduceMotion: reduceMotion)
        Haptics.shared.play(.selection)
        if reduceMotion {
            swapped.toggle()
        } else {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { swapped.toggle() }
        }
    }

    /// The small photo is out of sight: the big one held, or VoiceOver showing it whole.
    private var insetHidden: Bool {
        PostWholePhoto.hidesInset(hasInset: item.post.insetURL != nil, held: holdingBigPhoto,
                                  voiceOver: wholePhotoForVoiceOver, pinching: pinchHidesInset)
    }

    /// A press on the big photo, from touch-down to lift. Held `PostWholePhoto.minimumPress`,
    /// the small photo fades out so the whole shot shows; the lift, or the feed taking the
    /// touch to scroll, brings it back, and does nothing else. A tap (one of a double tap,
    /// say) lifts before then, so nothing shows.
    private func bigPhotoPressChanged(_ pressing: Bool) {
        holdTask?.cancel()
        holdTask = nil
        guard pressing, item.post.insetURL != nil else {
            setHoldingBigPhoto(false)
            return
        }
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: PostWholePhoto.minimumPress)
            guard !Task.isCancelled else { return }
            ReactionPickerFocus.dismiss(reduceMotion: reduceMotion)
            setHoldingBigPhoto(true)
        }
    }

    private func setHoldingBigPhoto(_ holding: Bool) {
        guard holdingBigPhoto != holding else { return }
        fadeInset { holdingBigPhoto = holding }
    }

    /// A hold on the big photo ended without a lift (the card gone, or the system took the
    /// touch): the small photo is back at once.
    private func endBigPhotoHold() {
        holdTask?.cancel()
        holdTask = nil
        holdingBigPhoto = false
    }

    /// VoiceOver's "Show whole photo", and "Show both photos" to undo it.
    private func toggleWholePhotoForVoiceOver() {
        fadeInset { wholePhotoForVoiceOver.toggle() }
    }

    /// The small photo fades out or back in; at once under Reduce Motion.
    private func fadeInset(_ change: () -> Void) {
        if reduceMotion {
            change()
        } else {
            withAnimation(.easeOut(duration: PostWholePhoto.fade), change)
        }
    }

    /// A tap on the inset swaps the two photos; the lift that ends a drag of it doesn't.
    private func tapInset() {
        if insetDragBlocksTap { return }
        if let ended = insetDragEndedAt, Date().timeIntervalSince(ended) < 0.5 { return }
        swap()
    }

    /// A sideways drag on the inset let go, at its end or cut off by the system: taps on the
    /// inset swap again, all but the lift that ended it.
    private func releaseInsetDrag() {
        insetDragBlocksTap = false
        insetDragEndedAt = Date()
    }

    /// Sideways, the inset follows the finger between the two top corners and settles in the
    /// one it is heading for. Measured on the screen, since the inset moves under the finger;
    /// a drag up or down leaves it be and scrolls the feed. Only the end commits a corner; a
    /// drag cut off without one springs back to where it was (`PostInsetDrag.reset`).
    private func insetDragGesture(from topLeft: CGRect, in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($insetDrag) { value, drag, _ in
                // A new drag: which way it first runs decides what it does.
                if drag == nil {
                    drag = PostInsetDrag(firstMove: value.translation, reduceMotion: reduceMotion)
                }
                guard drag?.sideways == true else { return }
                drag?.offset = insetCorner.dragOffset(value.translation.width, from: topLeft, in: size)
            }
            .onChanged { value in
                // The same first move decides it here too, kept for the drag's end.
                guard lastInsetDrag?.location != value.startLocation else { return }
                let sideways = PostInsetCorner.isSideways(value.translation)
                lastInsetDrag = PostInsetDragStart(location: value.startLocation, sideways: sideways)
                guard sideways else { return }
                insetDragBlocksTap = true
                ReactionPickerFocus.dismiss(reduceMotion: reduceMotion)
            }
            .onEnded { value in
                guard let drag = lastInsetDrag, drag.location == value.startLocation, drag.sideways else {
                    return
                }
                releaseInsetDrag()
                settleInset(in: insetCorner.settled(projectedX: value.predictedEndTranslation.width,
                                                    from: topLeft, in: size))
            }
    }

    /// The inset into `corner`, springing there from wherever it is (the finger, at a drag's
    /// end); straight there under Reduce Motion. A light tick when it changes corner.
    private func settleInset(in corner: PostInsetCorner) {
        if corner != insetCorner { Haptics.shared.play(.selection) }
        if reduceMotion {
            insetCorner = corner
        } else {
            withAnimation(PostInsetDrag.settle) { insetCorner = corner }
        }
    }

    // MARK: Header

    /// The username as the Live now row shows it, without the "@".
    private var displayName: String {
        item.isMine ? "You" : item.profile.username
    }

    private func header(live: Bool) -> some View {
        HStack(spacing: 8) {
            profileButton {
                // Left-aligned in its 44 pt target, so the avatar lines up with the photo.
                AvatarView(profile: item.profile, size: Self.avatarSize)
                    .frame(width: 44, height: 44, alignment: .leading)
            }
            // The name button says the same for VoiceOver.
            .accessibilityHidden(true)
            if dynamicTypeSize.isAccessibilitySize {
                // The status under the name, the pair as tall as the text, not two 44 pt rows.
                // Each still taps over 44 pt, reaching away from the other without taking
                // room: the name up into the space above the post, the status down past the
                // photo's top edge, short of its inset. They meet in the 2 pt between them.
                VStack(alignment: .leading, spacing: 2) {
                    nameLabel(minHeight: 0, reachUp: Self.stackedReach, reachDown: 1)
                    status(live: live, minHeight: 0, reachUp: 1, reachDown: Self.stackedReach)
                }
            } else {
                // Always one line: a long name is cut, the status keeps its size.
                HStack(spacing: 8) {
                    nameLabel(minHeight: 44)
                        .layoutPriority(0)
                    status(live: live, minHeight: 44)
                        .layoutPriority(1)
                }
            }
            Spacer(minLength: 0)
            menu
        }
    }

    /// `reachUp` and `reachDown`: how far the tap area runs above and below the words,
    /// without taking any room.
    private func nameLabel(minHeight: CGFloat, reachUp: CGFloat = 0, reachDown: CGFloat = 0) -> some View {
        profileButton {
            Text(displayName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppColors.text)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(minHeight: minHeight)
                .padding(.top, reachUp)
                .padding(.bottom, reachDown)
        }
        .padding(.top, -reachUp)
        .padding(.bottom, -reachDown)
        .accessibilityHint(onOpenProfile == nil ? "" : "Opens the profile")
    }

    /// "● Live · 4m" in green, a button to the night; otherwise "3h ago". `reachUp` and
    /// `reachDown` as for the name, on the button only.
    @ViewBuilder
    private func status(live: Bool, minHeight: CGFloat, reachUp: CGFloat = 0,
                        reachDown: CGFloat = 0) -> some View {
        let text = PostStatusLabel.text(takenAt: item.post.takenAt, nightIsLive: live, now: now)
        let spoken = PostStatusLabel.spokenText(takenAt: item.post.takenAt, nightIsLive: live, now: now)
        if live {
            Button(action: openNight) {
                // The same breathing dot as the night card and friends' nights.
                HStack(spacing: 5) {
                    LiveDot()
                    Text(PostStatusLabel.liveText(takenAt: item.post.takenAt, now: now))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.success)
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(minHeight: minHeight)
                .padding(.top, reachUp)
                .padding(.bottom, reachDown)
                .contentShape(Rectangle())
            }
            .buttonStyle(PostPressStyle())
            .padding(.top, -reachUp)
            .padding(.bottom, -reachDown)
            .accessibilityLabel(spoken)
            .accessibilityHint("Opens the night")
        } else {
            Text(text)
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel(spoken)
        }
    }

    /// `content` as a button that opens the profile; just `content` on my own posts.
    @ViewBuilder
    private func profileButton<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if onOpenProfile != nil {
            Button(action: openProfile) {
                content()
                    .contentShape(Rectangle())
            }
            .buttonStyle(PostPressStyle())
        } else {
            content()
        }
    }

    private var menu: some View {
        Menu {
            if item.isMine {
                Button(role: .destructive, action: onDelete) {
                    Text("Delete photo")
                }
            } else {
                Button(action: onReport) {
                    Text("Report photo")
                }
                Button(role: .destructive, action: onBlock) {
                    // Verbatim, so an underscore in a username is never read as Markdown.
                    Text(verbatim: "Block @\(item.profile.username)")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppColors.textSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More options")
    }

    // MARK: Photo

    private func photo(live: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.photoRadius, style: .continuous)
        return Color.clear
            .aspectRatio(3 / 4, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                GeometryReader { geometry in
                    photoLayers(in: geometry.size)
                }
            }
            .overlay(alignment: .bottomLeading) {
                PhotoStampChip(stamp: stamp)
                    .padding(10)
                    .allowsHitTesting(false)
            }
            .overlay {
                ReactionPop(reaction: PhotoDoubleTap.reaction, trigger: reactionBump?.id, reduceMotion: reduceMotion)
            }
            .clipShape(shape)
            .contentShape(shape)
            // The hold on the big photo is that photo's own (`layer`), under this: a tap lifts
            // before the hold starts, so a double tap reacts and never hides the small photo.
            .onTapGesture(count: 2) {
                doubleTapReact()
            }
            // Two fingers, alongside everything else: one-finger scrolling, taps, the hold
            // and the inset's drag never see it.
            .simultaneousGesture(pinchGesture)
            .scaleEffect(pinch?.scale ?? 1, anchor: pinch?.anchor ?? .center)
            .shadow(color: .black.opacity(pinch == nil ? 0 : 0.45), radius: pinch == nil ? 0 : 24,
                    y: pinch == nil ? 0 : 8)
            // The rest of the feed dims behind the pinched photo, deeper as it grows. Far past
            // the screen's edges, so it covers wherever the photo sits.
            .background {
                if let pinch {
                    Color.black
                        .opacity(PhotoPinch.dim(for: pinch.scale))
                        .frame(width: 6000, height: 6000)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            // One element: who, the stamp and when, like
            // "@mariana's photo, Margarita, drink 3, BAC 0.061 percent, live, 4 minutes ago".
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText(live: live))
            .accessibilityAddTraits(.isImage)
            .accessibilityActions {
                photoActions
            }
            .accessibilityFocused($photoFocused)
            .onChange(of: photoFocused) { _, focused in
                // VoiceOver moved on: the small photo is back.
                if !focused, wholePhotoForVoiceOver { wholePhotoForVoiceOver = false }
            }
    }

    /// Two fingers grow the photo about where they first came down.
    private var pinchGesture: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .updating($pinch) { value, pinch, _ in
                pinch = PhotoPinch(scale: PhotoPinch.scale(for: value.magnification), anchor: value.startAnchor)
            }
    }

    /// VoiceOver's actions on the photo: react, swap, show it whole, and reload when a photo
    /// didn't load ("Tap to retry" is inside the one element, out of VoiceOver's reach).
    @ViewBuilder
    private var photoActions: some View {
        Button(PhotoDoubleTap.actionName) {
            doubleTapReact()
        }
        if item.post.insetURL != nil {
            Button("Swap photos") {
                swap()
            }
            // What holding the big photo does, kept until VoiceOver moves on.
            Button(PostWholePhoto.actionName(showingWhole: wholePhotoForVoiceOver)) {
                toggleWholePhotoForVoiceOver()
            }
            // What dragging the small photo does.
            Button("Move small photo") {
                settleInset(in: insetCorner.opposite)
            }
        }
        if !failedPhotos.isEmpty {
            Button("Reload photo") {
                reloadFailed()
            }
        }
    }

    /// Both photos stay loaded and trade frames on a swap, so neither reloads: each is
    /// decoded for the whole frame (`FeedPhotoLoader.pixels`), which either can fill. The
    /// small one is always on top. Placed by `DualCaptureLayout`, like the camera and the
    /// saved photo, or mirrored into the top-right corner it was dragged to. The main photo
    /// is the big one as posted, the inset the small one, whichever camera took each; the
    /// feed loads their light copies when the server made them (`PhotoPost.feedMain`).
    @ViewBuilder
    private func photoLayers(in size: CGSize) -> some View {
        let full = CGRect(origin: .zero, size: size)
        let topLeft = DualCaptureLayout.insetRect(in: size)
        let dragX = insetDrag?.offset ?? 0
        let inset = insetCorner.rect(from: topLeft, in: size).offsetBy(dx: dragX, dy: 0)
        let scale = DualCaptureLayout.scale(for: size)
        let insetRadius = DualCaptureLayout.cornerRadius * scale
        let edge = DualCaptureLayout.borderWidth * scale
        let insetPhoto = item.post.feedInset
        let mainIsSmall = insetPhoto != nil && swapped
        let hidden = insetHidden
        let pixels = FeedPhotoLoader.pixels(forWidth: size.width, scale: displayScale)
        ZStack(alignment: .topLeading) {
            // The preview is the big photo's: the small one loads in no time anyway.
            layer(item.post.feedMain, preview: item.post.preview, pixels: pixels,
                  frame: mainIsSmall ? inset : full, small: mainIsSmall,
                  hidden: hidden, insetRadius: insetRadius, edge: edge)
            if let insetPhoto {
                layer(insetPhoto, preview: nil, pixels: pixels,
                      frame: swapped ? full : inset, small: !swapped,
                      hidden: hidden, insetRadius: insetRadius, edge: edge)
                // Tapping the inset, whichever photo it holds, swaps the two; dragging it
                // sideways moves it to the other top corner. On top, so a press here never
                // reaches the big photo's hold.
                Button {
                    tapInset()
                } label: {
                    Color.clear
                        .frame(width: inset.width, height: inset.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Alongside the feed's own scrolling, which keeps every drag up or down.
                .simultaneousGesture(insetDragGesture(from: topLeft, in: size))
                .onChange(of: insetDrag == nil) { _, cleared in
                    // Also when the system cut the drag off, and its end never ran.
                    if cleared, insetDragBlocksTap { releaseInsetDrag() }
                }
                // No swap or drag on a small photo out of sight.
                .allowsHitTesting(!hidden)
                .offset(x: inset.minX, y: inset.minY)
                .zIndex(2)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// One of the two photos. Pressing the big one reports to `bigPhotoPressChanged`: a long
    /// press that never completes, so it only says when the finger goes down and when it
    /// lifts, moves off (past 10 pt, a scroll) or is taken by the feed. The small photo sits
    /// under the inset's button, so its press never sees a touch; `hidden` fades it out.
    private func layer(_ photo: FeedPhotoSource, preview: Data?, pixels: CGSize, frame rect: CGRect,
                       small: Bool, hidden: Bool, insetRadius: CGFloat, edge: CGFloat) -> some View {
        let radius = small ? insetRadius : Self.photoRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let url = photo.url
        return PostPhotoImage(
            source: photo,
            preview: preview,
            pixels: pixels,
            small: small,
            reload: reloads[url] ?? 0,
            onRetry: { reload(url) },
            onFailedChange: { failed in setFailed(url, failed) }
        )
            .frame(width: rect.width, height: rect.height)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(Color.white, lineWidth: small ? edge : 0)
            }
            .contentShape(shape)
            .onLongPressGesture(minimumDuration: .infinity, maximumDistance: 10, perform: {},
                                onPressingChanged: { pressing in
                // Only the big photo starts a hold; any lift ends one, even after a swap.
                if !small || !pressing { bigPhotoPressChanged(pressing) }
            })
            .opacity(small && hidden ? 0 : 1)
            .offset(x: rect.minX, y: rect.minY)
            .zIndex(small ? 1 : 0)
    }

    private func accessibilityText(live: Bool) -> String {
        let who = item.isMine ? "Your photo" : "@\(item.profile.username)'s photo"
        let when = PostStatusLabel.spokenText(takenAt: item.post.takenAt, nightIsLive: live, now: now)
        let label = "\(who), \(stamp.spokenText), \(when)"
        return failedPhotos.isEmpty ? label : label + ", photo didn't load"
    }

    // MARK: Footer

    private var footer: some View {
        // nil: some may be from people I blocked, so no number (the sheet has it).
        let visible = store.summary.visibleCommentCount(blocked: friends.blockedUidSet)
        let count = visible ?? 0
        return HStack(alignment: .center, spacing: 8) {
            ReactionBar(store: store, canReact: true, bump: reactionBump)
                .layoutPriority(1)
            Spacer(minLength: 8)
            Button {
                openThread()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "bubble.left")
                        .font(.system(size: 14, weight: .semibold))
                    if count > 0 {
                        Text("\(count)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .contentTransition(.numericText(value: Double(count)))
                    }
                }
                .foregroundStyle(AppColors.textSecondary)
                .padding(.horizontal, 11)
                // Grows with the text at large sizes instead of spilling out of the capsule.
                .padding(.vertical, 6)
                .frame(minHeight: 32)
                .background { Capsule().fill(Color.white.opacity(0.06)) }
                .overlay { Capsule().stroke(AppColors.border, lineWidth: 1) }
                .fixedSize()
                // 44 × 44 hit target at least around the 32 pt capsule.
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.7),
                           value: count)
            }
            .buttonStyle(PostPressStyle())
            .accessibilityLabel(visible == nil ? "Comments" : (count == 1 ? "1 comment" : "\(count) comments"))
            .accessibilityHint("Opens the comments")
        }
    }
}

// MARK: - Pending post

/// How one of my photos on its way looks next to posted ones.
nonisolated enum PendingPostLook {
    /// Where a post on its way stands, for its card: one at a time.
    nonisolated enum Stage: Equatable {
        /// Its call is out, or about to go: blurred, "Posting…" and a spinner.
        case posting
        /// A try didn't go through, or the phone is offline: blurred, "Waiting to post" and
        /// "Retry now". Never a spinner that runs on with nothing happening.
        case waiting
        /// Posted, its answer unread, the feed's copy not here yet: clear, "Posted ✓".
        case posted
        /// Out of retries: dimmed, "Couldn't post" and Retry.
        case failed
    }

    /// A first try goes within seconds of the shot; past this, a post not yet sent says so.
    static let firstTryWindow: TimeInterval = 15

    static func stage(_ state: QueuedPost.State, attempts: Int, posted: Bool, offline: Bool,
                      takenAt: Date = .distantFuture, now: Date = Date()) -> Stage {
        if state == .failed { return .failed }
        if posted { return .posted }
        if state == .uploading { return .posting }
        // Waiting: a first try goes within seconds; after a try that didn't go through, with
        // no network, or with nothing sent a while after the shot, it says it is waiting.
        // A spinner only turns while something is actually happening.
        let firstTryLate = now.timeIntervalSince(takenAt) > firstTryWindow
        return attempts > 0 || offline || firstTryLate ? .waiting : .posting
    }

    /// Blurred until it's out (the owner's call, 2026-12-01).
    static func photoBlur(_ stage: Stage) -> CGFloat {
        stage == .posting || stage == .waiting ? 14 : 0
    }

    /// Dimmed only once it couldn't post.
    static func photoOpacity(_ stage: Stage) -> Double {
        stage == .failed ? 0.55 : 1
    }
}

/// One of my photos still on its way, from the copy on this phone (the inset already in
/// it): "Posting…", or "Couldn't post" with Retry once its retries have run out.
struct PendingPostCard: View {
    let post: QueuedPost
    /// Mine, once Social has it.
    let profile: FriendProfile?
    /// It has posted, but the server's answer couldn't be read, so this card stands in
    /// for the posted one until the feed brings it (`PhotoFeedStore.myPostedAwaiting`).
    var posted = false
    /// The phone has no network (`PhotoPostCenter.isOffline`): a waiting post says so
    /// rather than spin.
    var offline = false
    /// The feed's clock, for a first try that never went (`PendingPostLook.firstTryWindow`).
    var now = Date()
    /// "Delete photo" (the caller confirms).
    let onDelete: () -> Void

    @State private var photo: UIImage?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var failed: Bool { post.state == .failed }
    private var stage: PendingPostLook.Stage {
        PendingPostLook.stage(post.state, attempts: post.attempts, posted: posted, offline: offline,
                              takenAt: post.takenAt, now: now)
    }
    /// Retry (couldn't post) or Retry now (waiting), by the name and status.
    private var showsRetry: Bool { stage == .failed || stage == .waiting }

    private var stamp: PhotoStamp {
        PhotoStamp(drinkName: post.drinkName, drinkIcon: post.drinkIcon,
                   drinkNumber: post.drinkNumber, bac: post.bac)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Color.clear
                .aspectRatio(3 / 4, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    if let photo {
                        Image(uiImage: photo)
                            .resizable()
                            .scaledToFill()
                            // Opaque, so the blur never shows a pale rim at the corners.
                            .blur(radius: PendingPostLook.photoBlur(stage), opaque: true)
                    } else {
                        AppColors.surface
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    PhotoStampChip(stamp: stamp)
                        .padding(10)
                }
                .opacity(PendingPostLook.photoOpacity(stage))
                .animation(.easeOut(duration: 0.25), value: stage)
                .clipShape(RoundedRectangle(cornerRadius: PhotoPostCard.photoRadius, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Your photo, \(stamp.spokenText), \(spokenStage)")
                .accessibilityAddTraits(.isImage)
        }
        .task(id: post.localAssetId) {
            let size = CGSize(width: 360, height: 480)
            for await image in NightPhotoStore.thumbnail(for: post.localAssetId, size: size) {
                photo = image
            }
        }
    }

    /// At accessibility text sizes Retry drops under the name and status, so neither it
    /// nor "Couldn't post" is ever squeezed.
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                avatar
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        nameLabel
                        statusLabel
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        nameLabel
                        statusLabel
                    }
                }
                Spacer(minLength: 0)
                if showsRetry && !dynamicTypeSize.isAccessibilitySize {
                    retryButton
                }
                menu
            }
            if showsRetry && dynamicTypeSize.isAccessibilitySize {
                retryButton
                    .padding(.leading, 52)
            }
        }
    }

    private var avatar: some View {
        Group {
            if let profile {
                AvatarView(profile: profile, size: PhotoPostCard.avatarSize)
            } else {
                Circle()
                    .fill(AppColors.surface)
                    .frame(width: PhotoPostCard.avatarSize, height: PhotoPostCard.avatarSize)
            }
        }
        // Left-aligned in its 44 pt slot, like a posted photo's avatar, so it lines up
        // with the photo under it.
        .frame(width: 44, height: 44, alignment: .leading)
        .accessibilityHidden(true)
    }

    private var nameLabel: some View {
        Text("You")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppColors.text)
            .lineLimit(1)
    }

    private var spokenStage: String {
        switch stage {
        case .posting: return "posting"
        case .waiting: return "waiting to post"
        case .posted: return "posted"
        case .failed: return "couldn't post"
        }
    }

    @ViewBuilder
    private var statusLabel: some View {
        if failed {
            Text("Couldn't post")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppColors.danger)
                .lineLimit(1)
                .fixedSize()
        } else if posted {
            Label("Posted", systemImage: "checkmark")
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .fixedSize()
        } else if stage == .waiting {
            Text(offline ? "Waiting for network" : "Waiting to post")
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
                .lineLimit(1)
                .fixedSize()
        } else {
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                    .tint(AppColors.textSecondary)
                Text("Posting…")
                    .font(.caption)
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// "Retry" on one that couldn't post; "Retry now" on one waiting out its back-off,
    /// which sends every waiting post now (the 5 s spacing still holds).
    private var retryButton: some View {
        Button {
            Haptics.shared.play(.selection)
            if failed {
                PhotoPostCenter.shared.retry(post.localAssetId)
            } else {
                PhotoPostCenter.shared.makeDueNow()
            }
        } label: {
            PillLabel(title: failed ? "Retry" : "Retry now", color: AppColors.accent)
        }
        .buttonStyle(PostPressStyle())
        .accessibilityHint("Tries posting this photo again")
    }

    private var menu: some View {
        Menu {
            if failed {
                // Stops trying; the photo stays in the night on this phone.
                Button {
                    PhotoPostCenter.shared.discard(localAssetIds: [post.localAssetId])
                } label: {
                    Text("Don't post")
                }
            }
            Button(role: .destructive) {
                onDelete()
            } label: {
                Text("Delete photo")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppColors.textSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More options")
    }
}

// MARK: - Photos that didn't post

/// The photos of nights that are over (or older than 12 hours) that couldn't post, folded
/// into one compact row so they never sit at the top of the hub as full cards: "2 photos
/// didn't post", Retry, and Discard, which stops trying and keeps each photo in its night
/// on this phone.
struct FailedPostsRow: View {
    let posts: [QueuedPost]

    private var ids: [String] { posts.map(\.localAssetId) }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    var body: some View {
        // One line when it fits; at large text sizes the buttons go under the words.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title(minHeight: 44)
                Spacer(minLength: 8)
                buttons
            }
            // The words, then the buttons close under them: no 44 pt row of air between.
            VStack(alignment: .leading, spacing: 2) {
                title(minHeight: 0)
                    .padding(.top, 10)
                buttons
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { shape.fill(AppColors.surface) }
        .overlay { shape.strokeBorder(AppColors.border, lineWidth: 1).allowsHitTesting(false) }
    }

    private func title(minHeight: CGFloat) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(AppColors.danger)
                .accessibilityHidden(true)
            Text(FailedPostsCopy.title(count: posts.count))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppColors.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: minHeight)
        .accessibilityElement(children: .combine)
    }

    /// Side by side when they fit; at the largest text sizes on a small phone, one under
    /// the other rather than running off the row.
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                retryButton
                discardButton
            }
            VStack(alignment: .leading, spacing: 4) {
                retryButton
                discardButton
            }
        }
    }

    private var retryButton: some View {
        Button {
            retryAll()
        } label: {
            PillLabel(title: "Retry", color: AppColors.accent)
        }
        .buttonStyle(PostPressStyle())
        .accessibilityHint(posts.count == 1 ? "Tries posting it again" : "Tries posting them again")
    }

    private var discardButton: some View {
        Button {
            discardAll()
        } label: {
            PillLabel(title: "Discard", color: AppColors.textSecondary)
        }
        .buttonStyle(PostPressStyle())
        .accessibilityHint(posts.count == 1 ? "Stops trying. The photo stays in your night."
                                            : "Stops trying. The photos stay in your nights.")
    }

    private func retryAll() {
        Haptics.shared.play(.selection)
        PhotoPostCenter.shared.retry(localAssetIds: ids)
    }

    private func discardAll() {
        Haptics.shared.play(.selection)
        PhotoPostCenter.shared.discard(localAssetIds: ids)
    }
}

/// An outlined pill button's label: at least 32 pt tall to see and 44 pt to tap, growing
/// with the text at large sizes rather than squeezing it (it never shrinks to "R").
private struct PillLabel: View {
    let title: String
    let color: Color

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 32)
            .overlay { Capsule().strokeBorder(color, lineWidth: 1.5) }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}

// MARK: - Loading

/// The slow highlight that crosses a post while it loads: a soft band, brightest in its
/// middle, from just off the left edge to just off the right once every `period`, every
/// placeholder on screen in step.
nonisolated enum SkeletonSweep {
    /// One crossing, in seconds.
    static let period: TimeInterval = 1.4
    /// The band's width, as a share of what it crosses.
    static let bandShare: CGFloat = 0.6
    /// The white at the band's middle: a hint of light, never a flash.
    static let highlightOpacity: Double = 0.06

    /// How far through its crossing the sweep is at `time` (seconds on any clock), from 0
    /// up to but never 1. Times before the clock's start still run forward; a time that
    /// isn't a number is the start.
    static func phase(at time: TimeInterval) -> Double {
        guard time.isFinite else { return 0 }
        let phase = time.truncatingRemainder(dividingBy: period) / period
        let wrapped = phase < 0 ? phase + 1 : phase
        return wrapped < 1 ? wrapped : 0
    }

    /// The band's width across `width`; none across nothing or a width that isn't a number.
    static func bandWidth(for width: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0 else { return 0 }
        return width * bandShare
    }

    /// The band's leading edge at `phase`: fully off the left at 0, fully off the right at
    /// 1. A phase outside that is held to it.
    static func bandOffset(phase: Double, width: CGFloat, band: CGFloat) -> CGFloat {
        let held = min(max(phase.isFinite ? phase : 0, 0), 1)
        return -band + CGFloat(held) * (width + band)
    }
}

/// A post still loading, in a post's shape: the avatar's circle left in its 44 pt slot, a
/// bar for the name, and the 3:4 photo with the posts' corners, in the soft surface tones
/// with one slow sweep across them all (still under Reduce Motion). One "Loading" for
/// VoiceOver wherever it shows.
struct PostSkeletonCard: View {
    init() {}

    var body: some View {
        bones
            .overlay {
                // One sweep across the whole card, lighting only the shapes.
                SkeletonSweepBand()
                    .mask { bones }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading")
    }

    /// The same layout as a post's header and photo (`PhotoPostCard`).
    private var bones: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(AppColors.surfaceElevated)
                    .frame(width: PhotoPostCard.avatarSize, height: PhotoPostCard.avatarSize)
                    // Left in its 44 pt slot, like a post's avatar, in line with the photo.
                    .frame(width: 44, height: 44, alignment: .leading)
                    .accessibilityHidden(true)
                Capsule()
                    .fill(AppColors.surfaceElevated)
                    .frame(width: 110, height: 12)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            // The same surface as a posted photo still loading, so one becomes the other
            // without a change of tone.
            RoundedRectangle(cornerRadius: PhotoPostCard.photoRadius, style: .continuous)
                .fill(AppColors.surface)
                .aspectRatio(3 / 4, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
    }
}

/// The loading sweep's band, filling what it is laid over and running past its edges, so
/// mask or clip it to the shapes it lights. Left out under Reduce Motion, which leaves the
/// surface still.
private struct SkeletonSweepBand: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !reduceMotion {
            GeometryReader { geometry in
                let width = geometry.size.width
                let band = SkeletonSweep.bandWidth(for: width)
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
                    let phase = SkeletonSweep.phase(at: context.date.timeIntervalSinceReferenceDate)
                    gradient
                        .frame(width: band, height: geometry.size.height)
                        .offset(x: SkeletonSweep.bandOffset(phase: phase, width: width, band: band))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var gradient: LinearGradient {
        let clear = Color.white.opacity(0)
        let light = Color.white.opacity(SkeletonSweep.highlightOpacity)
        return LinearGradient(colors: [clear, light, clear], startPoint: .leading, endPoint: .trailing)
    }
}

// MARK: - Pieces

/// The stamp on a post, bottom-left on a dark frosted chip, the BAC in its stage colour:
/// exactly as the camera showed it before the shot.
struct PhotoStampChip: View {
    let stamp: PhotoStamp

    var body: some View {
        HStack(spacing: 5) {
            if let glyph = stamp.glyph {
                Text(glyph)
                    .font(.footnote)
            }
            PhotoStampLabel(stamp: stamp, font: .footnote.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            // A pill on one line; still covers both lines when the BAC wraps.
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            ZStack {
                shape.fill(.ultraThinMaterial)
                // Darker still, so the stamp reads on a bright photo.
                shape.fill(Color.black.opacity(0.25))
            }
        }
        .environment(\.colorScheme, .dark)
        // The photo's own label says it.
        .accessibilityHidden(true)
    }
}

/// A stamp's words, its BAC in the stage colour. When the line doesn't fit (the largest
/// text sizes, a long drink name), the BAC moves to a line of its own and only the drink
/// name is cut: the BAC is never shrunk or cut.
struct PhotoStampLabel: View {
    let stamp: PhotoStamp
    let font: Font

    var body: some View {
        let parts = stamp.parts
        ViewThatFits(in: .horizontal) {
            Text(NightCameraView.stampText(stamp))
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    Text(parts.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(parts.count)
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle(AppColors.text)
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

/// One of a post's two photos: drawn at once when it is in memory (`FeedPhotoLoader`);
/// while it loads, the post's preview stretched and blurred under it (the big photo's), or
/// without one the soft surface with the loading sweep across it (like `PostSkeletonCard`;
/// the inset's at its own size), the photo fading in over it once it has; and if it can't,
/// a quiet placeholder that loads it again on a tap. The card keeps the reload count and
/// hears when it fails, so VoiceOver (which can't reach "Tap to retry" inside the photo's
/// one element) gets a "Reload photo" action.
private struct PostPhotoImage: View {
    /// What to load, and the photo as posted (where mine just uploaded are kept).
    let source: FeedPhotoSource
    /// The post's tiny preview, drawn blurred while the photo loads; nil for the inset.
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
    /// The photo as this view loaded it, and for which key: one that lands after the photo
    /// or its size changed never shows.
    @State private var loaded: LoadedPhoto? = nil
    @State private var failed = false

    private struct LoadedPhoto {
        let key: String
        let image: UIImage
    }

    private var key: String { FeedPhotoLoader.key(source.url, pixels: pixels) }

    /// The photo to draw: as loaded here, else straight from memory (scrolled back to,
    /// loaded ahead, or back from a pushed screen), so a photo in memory never flashes its
    /// placeholder first.
    private var photo: UIImage? {
        if let loaded, loaded.key == key { return loaded.image }
        return FeedPhotoLoader.shared.cachedImage(for: source.url, pixels: pixels)
    }

    /// The post's preview as drawn: decoded and blurred once, then from memory.
    private var blurredPreview: UIImage? {
        guard let preview else { return nil }
        return FeedPhotoLoader.shared.previewImage(preview, for: source.postedURL)
    }

    var body: some View {
        let uploaded: UIImage? = PostedPhotoCache.shared.image(for: source.postedURL)
        let previewImage: UIImage? = uploaded == nil ? blurredPreview : nil
        ZStack {
            // One of mine this phone just uploaded: drawn at once, never loaded again.
            if let uploaded {
                Image(uiImage: uploaded)
                    .resizable()
                    .scaledToFill()
            } else {
                // Instead of a dark box while the photo loads: the post's preview, already
                // blurred, so it only stretches; under the photo, it costs nothing more.
                if let previewImage {
                    Image(uiImage: previewImage)
                        .resizable()
                        .scaledToFill()
                }
                if let photo {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else if failed {
                    failurePlaceholder
                        .onAppear { onFailedChange(true) }
                        .onDisappear { onFailedChange(false) }
                } else if previewImage == nil {
                    // Nothing under Reduce Motion: the surface alone, still.
                    SkeletonSweepBand()
                }
            }
        }
        // The whole frame in every state, on the surface, which stays put: the sweep
        // crosses it while the photo loads, and the photo fades in over it.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.surface)
        .task(id: key) {
            await load()
        }
        .onDisappear {
            // Off screen, the photo is left to the loader's memory, which lets it go when
            // memory runs short; back on screen it comes from there at once.
            loaded = nil
        }
        .id(reload)
    }

    /// Loads the photo unless it is here already. It fades in over 0.2 s (under Reduce
    /// Motion it is simply there); a failure brings up the retry placeholder. A load cut off
    /// (the row scrolled away, a new size) changes nothing: the photo still lands in memory.
    private func load() async {
        let key = self.key
        guard loaded?.key != key,
              pixels.width >= 1, pixels.height >= 1,
              PostedPhotoCache.shared.image(for: source.postedURL) == nil
        else { return }
        if failed { failed = false }
        do {
            let image = try await FeedPhotoLoader.shared.image(for: source.url, pixels: pixels)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                loaded = LoadedPhoto(key: key, image: image)
            }
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
    }

    /// The inset is under the swap button: a tap there swaps, and the photo, big now,
    /// offers the retry.
    private var failurePlaceholder: some View {
        Button {
            onRetry()
        } label: {
            ZStack {
                AppColors.surface
                VStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: small ? 16 : 28, weight: .semibold))
                    if !small {
                        Text("Couldn't load this photo")
                            .font(.footnote)
                        Text("Tap to retry")
                            .font(.footnote.weight(.semibold))
                    }
                }
                .foregroundStyle(AppColors.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The newest comment on a photo, in one row that opens the rest.
private struct LatestCommentRow: View {
    let comment: ThreadComment
    let now: Date
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(words)
                    .font(.footnote)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
                Text(FriendNightFormat.ago(now.timeIntervalSince(comment.at)))
                    .font(.caption2)
                    .foregroundStyle(AppColors.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04))
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(PostPressStyle())
        .accessibilityLabel("Latest comment, @\(comment.username): \(comment.text)")
        .accessibilityHint("Opens the comments")
    }

    /// "@beto " in bold, then the text with mentioned names in the accent colour.
    private var words: AttributedString {
        var result = AttributedString("@\(comment.username) ")
        result.font = Font.footnote.weight(.semibold)
        result.foregroundColor = AppColors.text
        for (text, isMention) in MentionText.segments(comment.text, mentions: comment.mentions) {
            var part = AttributedString(text)
            part.foregroundColor = isMention ? AppColors.accent : AppColors.textSecondary
            if isMention { part.font = Font.footnote.weight(.semibold) }
            result += part
        }
        return result
    }
}

/// A light press: dims and settles a touch. No scale under Reduce Motion.
private struct PostPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: - Double-tap pop

/// The reaction a double tap sends, big on the photo: it pops in, holds a moment and fades,
/// about a second in all. A plain fade under Reduce Motion. Drawn only, never in the way.
private struct ReactionPop: View {
    let reaction: Reaction
    /// Changes with each double tap.
    let trigger: Int?
    let reduceMotion: Bool

    private struct Frame {
        var scale: CGFloat
        var opacity: Double
    }

    var body: some View {
        Text(reaction.emoji)
            .font(.system(size: 96))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
            .keyframeAnimator(initialValue: Frame(scale: reduceMotion ? 1 : 0.4, opacity: 0),
                              trigger: trigger) { content, frame in
                content
                    .scaleEffect(frame.scale)
                    .opacity(frame.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    SpringKeyframe(reduceMotion ? 1 : 1.15, duration: 0.25, spring: .bouncy)
                    SpringKeyframe(1, duration: 0.2)
                    LinearKeyframe(1, duration: 0.35)
                    LinearKeyframe(reduceMotion ? 1 : 0.92, duration: 0.25)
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

// MARK: - Loading the feed's photos

/// Loads the feed's photos in place of AsyncImage, so they show fast however many friends
/// post. Each is decoded once, off the main thread, at the size the card draws it, and kept
/// in memory, so scrolling back never loads it again; the file stays on disk in
/// `URLCache.shared` (sized at launch), so a later launch doesn't download it again. A URL
/// downloads once at a time however many ask for it (its card, the feed loading ahead), and
/// a load nobody waits for any more (its row scrolled away) still finishes, into memory, for
/// when the row comes back.
nonisolated final class FeedPhotoLoader: @unchecked Sendable {
    static let shared = FeedPhotoLoader()

    /// The preview's long side as drawn and blurred: twice the 32 px it comes at, so the
    /// blur is smooth before the photo's whole frame stretches it.
    static let previewSide = 64

    private let lock = NSLock()
    /// Photos decoded at the size drawn, by `key`. They cost their bytes, so memory, not a
    /// count, decides how many stay (about twenty big ones), and NSCache lets them go when
    /// memory runs short.
    private let images = NSCache<NSString, UIImage>()
    /// Previews decoded and blurred, by the photo as posted.
    private let previews = NSCache<NSString, UIImage>()
    /// Previews that turned out not to be images: never decoded again.
    private var badPreviews: Set<String> = []
    /// Downloads under way, by URL, and loads (a download, then a decode), by `key`. Each
    /// takes itself out when done, by its token, never a newer one under the same key.
    private var downloads: [URL: Download] = [:]
    private var loads: [String: Load] = [:]

    private nonisolated struct Download {
        let token: UUID
        let task: Task<Data, Error>
    }

    private nonisolated struct Load {
        let token: UUID
        let task: Task<UIImage, Error>
    }

    private nonisolated enum LoadError: Error {
        /// No 2xx answer with a body.
        case badResponse
        /// Bytes ImageIO can't read as an image.
        case undecodable
    }

    init() {
        images.totalCostLimit = 150 * 1024 * 1024
        previews.countLimit = 300
    }

    /// The pixels a post's photos are decoded to fill: the card's 3:4 frame at the screen's
    /// scale. The card and the feed loading ahead both start from the photo's width, so they
    /// ask for the same size and share one load. Zero while the width isn't known.
    static func pixels(forWidth width: CGFloat, scale: CGFloat) -> CGSize {
        guard width.isFinite, scale.isFinite, width > 0, scale > 0 else { return .zero }
        let pixelWidth = min(width * scale, 10_000)
        return CGSize(width: pixelWidth.rounded(), height: (pixelWidth * 4 / 3).rounded())
    }

    /// What a photo is kept under: its URL and the pixels it was decoded to fill.
    static func key(_ url: URL, pixels: CGSize) -> String {
        "\(whole(pixels.width))x\(whole(pixels.height)) \(url.absoluteString)"
    }

    /// A size as whole pixels, never trapping on a bad value.
    private static func whole(_ value: CGFloat) -> Int {
        value.isFinite ? Int(min(max(value, 0), 100_000).rounded()) : 0
    }

    /// The photo at `url` already in memory at that size: drawn at once, with no load.
    func cachedImage(for url: URL, pixels: CGSize) -> UIImage? {
        images.object(forKey: Self.key(url, pixels: pixels) as NSString)
    }

    /// The photo at `url` decoded to fill `pixels`: from memory, else from its load under way,
    /// else from a new one. A caller that stops waiting doesn't stop the load (others may
    /// be waiting on it too): it still lands in memory.
    func image(for url: URL, pixels: CGSize) async throws -> UIImage {
        if let image = cachedImage(for: url, pixels: pixels) { return image }
        return try await load(url, pixels: pixels, priority: .userInitiated).value
    }

    /// Starts loading the photos of posts the feed is about to show, behind those on screen,
    /// and gets their previews ready. Skips mine just uploaded (drawn from `PostedPhotoCache`)
    /// and anything in memory or under way already.
    func prefetch(_ posts: [PhotoPost], pixels: CGSize) {
        guard pixels.width >= 1, pixels.height >= 1 else { return }
        for post in posts {
            for photo in post.feedPhotos
            where PostedPhotoCache.shared.image(for: photo.postedURL) == nil
                && cachedImage(for: photo.url, pixels: pixels) == nil {
                _ = load(photo.url, pixels: pixels, priority: .utility)
            }
            let postedURL = post.mainURL
            if let preview = post.preview, previews.object(forKey: postedURL.absoluteString as NSString) == nil {
                Task.detached(priority: .utility) { [self] in
                    _ = self.previewImage(preview, for: postedURL)
                }
            }
        }
    }

    /// The preview `data` of the photo posted at `url`, decoded and blurred once, then from
    /// memory. nil when it isn't an image.
    func previewImage(_ data: Data, for url: URL) -> UIImage? {
        let key = url.absoluteString
        if let image = previews.object(forKey: key as NSString) { return image }
        guard !isBadPreview(key) else { return nil }
        guard let image = Self.blurredPreview(data) else {
            markBadPreview(key)
            return nil
        }
        previews.setObject(image, forKey: key as NSString)
        return image
    }

    /// Signed out: nothing of that account's feed stays in memory.
    func removeAll() {
        images.removeAllObjects()
        previews.removeAllObjects()
        lock.lock()
        defer { lock.unlock() }
        badPreviews.removeAll()
    }

    /// The load of `url` at `pixels`: the one under way, or a new one. Detached, so a caller
    /// that stops waiting never cuts it short, and off the main thread, decode included.
    private func load(_ url: URL, pixels: CGSize, priority: TaskPriority) -> Task<UIImage, Error> {
        let key = Self.key(url, pixels: pixels)
        lock.lock()
        defer { lock.unlock() }
        if let existing = loads[key] { return existing.task }
        let token = UUID()
        let task = Task.detached(priority: priority) { [self] () async throws -> UIImage in
            defer { self.finishLoad(key, token: token) }
            let data = try await self.download(url, priority: priority).value
            guard let image = FeedPhotoLoader.decode(data, filling: pixels) else {
                // Not a photo, though the answer said it was (a Wi-Fi login page answers
                // anything): never kept, so a retry asks again.
                URLCache.shared.removeCachedResponse(for: FeedPhotoLoader.photoRequest(url))
                throw LoadError.undecodable
            }
            self.images.setObject(image, forKey: key as NSString, cost: FeedPhotoLoader.cost(of: image))
            return image
        }
        loads[key] = Load(token: token, task: task)
        return task
    }

    /// The download of `url`: the one under way, or a new one.
    private func download(_ url: URL, priority: TaskPriority) -> Task<Data, Error> {
        lock.lock()
        defer { lock.unlock() }
        if let existing = downloads[url] { return existing.task }
        let token = UUID()
        let task = Task.detached(priority: priority) { [self] () async throws -> Data in
            defer { self.finishDownload(url, token: token) }
            return try await FeedPhotoLoader.fetch(url)
        }
        downloads[url] = Download(token: token, task: task)
        return task
    }

    private func finishLoad(_ key: String, token: UUID) {
        lock.lock()
        defer { lock.unlock() }
        if loads[key]?.token == token { loads[key] = nil }
    }

    private func finishDownload(_ url: URL, token: UUID) {
        lock.lock()
        defer { lock.unlock() }
        if downloads[url]?.token == token { downloads[url] = nil }
    }

    private func isBadPreview(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return badPreviews.contains(key)
    }

    private func markBadPreview(_ key: String) {
        lock.lock()
        defer { lock.unlock() }
        badPreviews.insert(key)
    }

    /// How a photo is asked for. A post's photo never changes at its URL, so a copy on disk is
    /// used whatever its age, without asking the server again.
    private static func photoRequest(_ url: URL) -> URLRequest {
        URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 30)
    }

    /// The bytes at `url`, from disk when they are there. An answer that isn't a photo is
    /// never kept, so a retry asks again.
    private static func fetch(_ url: URL) async throws -> Data {
        let request = photoRequest(url)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty else {
            URLCache.shared.removeCachedResponse(for: request)
            throw LoadError.badResponse
        }
        return data
    }

    /// What a decoded photo costs in memory.
    private static func cost(of image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 0 }
        return cgImage.bytesPerRow * cgImage.height
    }

    /// `data` decoded to fill `target` pixels, scaled to fill as the card draws it. ImageIO
    /// reads it straight at that size, so a 12 MP photo never sits whole in memory, and here
    /// rather than on the main thread the first time it is drawn. Never larger than the
    /// photo; whole when its size can't be read. nil when it isn't an image.
    static func decode(_ data: Data, filling target: CGSize) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary),
              CGImageSourceGetCount(source) > 0
        else { return nil }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let longSide = decodedLongSide(of: pixelSize(of: source), filling: target) {
            options[kCGImageSourceThumbnailMaxPixelSize] = longSide
        }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// The long side to decode a photo of `size` at, so that scaled to fill it still covers
    /// `target` pixel for pixel; never more than its own. nil when either size is unknown.
    static func decodedLongSide(of size: CGSize?, filling target: CGSize) -> Int? {
        guard let size,
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              target.width.isFinite, target.height.isFinite, target.width > 0, target.height > 0
        else { return nil }
        let scale = min(1, max(target.width / size.width, target.height / size.height))
        return max(1, Int((max(size.width, size.height) * scale).rounded()))
    }

    /// The photo's size as drawn, its orientation applied: nil when it can't be read.
    private static func pixelSize(of source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0
        else { return nil }
        // EXIF orientations 5 to 8 turn the photo a quarter: drawn, its sides swap.
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return (5...8).contains(orientation)
            ? CGSize(width: height, height: width)
            : CGSize(width: width, height: height)
    }

    /// The preview decoded, drawn at `previewSide` pixels on its long side and blurred there
    /// (two box blur passes, close to a Gaussian), so on screen it only stretches: no blur to
    /// draw while the feed scrolls. nil when it isn't an image.
    static func blurredPreview(_ data: Data) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: previewSide
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let tiny = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              tiny.width > 0, tiny.height > 0
        else { return nil }
        let longSide = Double(max(tiny.width, tiny.height))
        let width = max(1, Int((Double(tiny.width) * Double(previewSide) / longSide).rounded()))
        let height = max(1, Int((Double(tiny.height) * Double(previewSide) / longSide).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(tiny, in: CGRect(x: 0, y: 0, width: width, height: height))
        let count = width * height * 4
        if context.bytesPerRow == width * 4, let buffer = context.data {
            let bytes = UnsafeMutableBufferPointer(start: buffer.bindMemory(to: UInt8.self, capacity: count), count: count)
            var pixels = Array(bytes)
            for _ in 0..<2 {
                pixels = boxBlur(pixels, width: width, height: height, radius: 2)
            }
            for index in 0..<count {
                bytes[index] = pixels[index]
            }
        }
        guard let blurred = context.makeImage() else { return nil }
        return UIImage(cgImage: blurred)
    }

    /// One box blur pass over RGBA `pixels`, `radius` pixels each way: along each row, then
    /// down each column, each byte the rounded average of its window, the edges repeating
    /// their last pixel. Unchanged without a radius or with the wrong number of bytes.
    static func boxBlur(_ pixels: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        guard radius > 0, width > 0, height > 0, pixels.count == width * height * 4 else { return pixels }
        let window = 2 * radius + 1
        // One direction: `lines` lines of `length` pixels, `offset(line, position)` the
        // pixel's place in the image.
        func pass(_ source: [UInt8], lines: Int, length: Int, offset: (Int, Int) -> Int) -> [UInt8] {
            var result = source
            for line in 0..<lines {
                for position in 0..<length {
                    for channel in 0..<4 {
                        var sum = 0
                        for step in -radius...radius {
                            let neighbour = min(max(position + step, 0), length - 1)
                            sum += Int(source[offset(line, neighbour) * 4 + channel])
                        }
                        result[offset(line, position) * 4 + channel] = UInt8((sum + window / 2) / window)
                    }
                }
            }
            return result
        }
        let rows = pass(pixels, lines: height, length: width) { y, x in y * width + x }
        return pass(rows, lines: width, length: height) { x, y in y * width + x }
    }
}

/// Which posts' photos the feed loads before their rows show (`FeedPhotoLoader.prefetch`).
nonisolated enum FeedPhotoPrefetch {
    /// Posts loaded ahead of the one that just came on screen: about three screens of feed.
    static let ahead = 5
    /// Posts loaded first when the app comes back to the feed: the newest.
    static let top = 5

    /// The `count` posts after the one with `id`, nearest first; none when it isn't there.
    static func posts(after id: String, in items: [PhotoFeedItem],
                      count: Int = FeedPhotoPrefetch.ahead) -> [PhotoPost] {
        guard count > 0, let index = items.firstIndex(where: { $0.id == id }) else { return [] }
        return items[(index + 1)...].prefix(count).map(\.post)
    }

    /// The first `count` posts: the newest.
    static func first(_ items: [PhotoFeedItem], count: Int = FeedPhotoPrefetch.top) -> [PhotoPost] {
        guard count > 0 else { return [] }
        return items.prefix(count).map(\.post)
    }
}
