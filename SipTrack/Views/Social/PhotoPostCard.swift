import SwiftUI
import UIKit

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

// MARK: - Post

/// One photo on the hub: who posted it and how long ago (green "● Live" while their night
/// is on; tap it for the night), the photo with the other camera inset top-left (tap the
/// inset to swap the two; double tap the photo to cheers), the stamp, reactions and
/// comments, and ⋯ (Delete on mine; Report and Block on a friend's).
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
    @ObservedObject private var store: NightThreadStore
    /// The store this card holds while on screen, so its listeners stop once the card
    /// (and the comment sheet) is gone.
    @State private var heldStore: NightThreadStore?
    /// The front camera fills the frame and the back one is the inset.
    @State private var swapped = false
    /// The 🍻 popping over the photo after a double tap, and which pop is the latest.
    @State private var cheersShown = false
    @State private var cheersID = 0

    /// The posts' corners, the same as the camera's frame.
    static let photoRadius: CGFloat = 16
    static let avatarSize: CGFloat = 32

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
            photo(live: live)
            footer
                // 44 pt hit targets inside, 32 pt visuals: keep the visual rhythm.
                .padding(.vertical, -4)
                .zIndex(1)
        }
        .onAppear(perform: holdStore)
        .onDisappear(perform: releaseStore)
        .onChange(of: store.key) { _, _ in holdStore() }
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

    /// Double tap: the default reaction (never taking it back), a tap, and a 🍻.
    private func cheer() {
        ReactionPickerFocus.dismiss(reduceMotion: reduceMotion)
        Haptics.shared.play(.light)
        if store.myReaction != .beer {
            Task { await store.react(.beer) }
        }
        cheersID &+= 1
        let id = cheersID
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.55)) {
            cheersShown = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard cheersID == id else { return }
            withAnimation(.easeOut(duration: 0.25)) { cheersShown = false }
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

    // MARK: Header

    private var displayName: String {
        item.isMine ? "You" : "@\(item.profile.username)"
    }

    private func header(live: Bool) -> some View {
        HStack(spacing: 8) {
            profileButton {
                AvatarView(profile: item.profile, size: Self.avatarSize)
                    .frame(width: 44, height: 44)
            }
            // The name button says the same for VoiceOver.
            .accessibilityHidden(true)
            // One line when it fits; at large text sizes the status drops under the name.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    nameLabel
                    status(live: live)
                }
                VStack(alignment: .leading, spacing: 0) {
                    nameLabel
                    status(live: live)
                }
            }
            Spacer(minLength: 0)
            menu
        }
    }

    private var nameLabel: some View {
        profileButton {
            Text(displayName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppColors.text)
                .lineLimit(1)
                .frame(minHeight: 44)
        }
        .accessibilityHint(onOpenProfile == nil ? "" : "Opens the profile")
    }

    /// "● Live · 4m" in green, a button to the night; otherwise "3h ago".
    @ViewBuilder
    private func status(live: Bool) -> some View {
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
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PostPressStyle())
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
                if cheersShown {
                    Text(Reaction.beer.emoji)
                        .font(.system(size: 88))
                        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .clipShape(shape)
            .contentShape(shape)
            .onTapGesture(count: 2, perform: cheer)
            // One element: who, the stamp and when, like
            // "@mariana's photo, Margarita, drink 3, BAC 0.061 percent, live, 4 minutes ago".
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText(live: live))
            .accessibilityAddTraits(.isImage)
            .accessibilityAction(named: "Cheers", cheer)
            .accessibilityActions {
                if item.post.insetURL != nil {
                    Button("Swap photos", action: swap)
                }
            }
    }

    /// Both photos stay loaded and trade frames on a swap, so neither reloads; the small
    /// one is always on top. Placed by `DualCaptureLayout`, like the camera and the saved
    /// photo.
    @ViewBuilder
    private func photoLayers(in size: CGSize) -> some View {
        let full = CGRect(origin: .zero, size: size)
        let inset = DualCaptureLayout.insetRect(in: size)
        let scale = DualCaptureLayout.scale(for: size)
        let insetRadius = DualCaptureLayout.cornerRadius * scale
        let edge = DualCaptureLayout.borderWidth * scale
        let front = item.post.insetURL
        let backIsSmall = front != nil && swapped
        ZStack(alignment: .topLeading) {
            layer(item.post.mainURL, frame: backIsSmall ? inset : full, small: backIsSmall,
                  insetRadius: insetRadius, edge: edge)
            if let front {
                layer(front, frame: swapped ? full : inset, small: !swapped,
                      insetRadius: insetRadius, edge: edge)
                // Tapping the inset, whichever photo it holds, swaps the two.
                Button(action: swap) {
                    Color.clear
                        .frame(width: inset.width, height: inset.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: inset.minX, y: inset.minY)
                .zIndex(2)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func layer(_ url: URL, frame rect: CGRect, small: Bool, insetRadius: CGFloat,
                       edge: CGFloat) -> some View {
        let radius = small ? insetRadius : Self.photoRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return PostPhotoImage(url: url, small: small)
            .frame(width: rect.width, height: rect.height)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(Color.white, lineWidth: small ? edge : 0)
            }
            .contentShape(shape)
            .offset(x: rect.minX, y: rect.minY)
            .zIndex(small ? 1 : 0)
    }

    private func accessibilityText(live: Bool) -> String {
        let who = item.isMine ? "Your photo" : "@\(item.profile.username)'s photo"
        let when = PostStatusLabel.spokenText(takenAt: item.post.takenAt, nightIsLive: live, now: now)
        return "\(who), \(stamp.spokenText), \(when)"
    }

    // MARK: Footer

    private var footer: some View {
        // nil: some may be from people I blocked, so no number (the sheet has it).
        let visible = store.summary.visibleCommentCount(blocked: friends.blockedUidSet)
        let count = visible ?? 0
        return HStack(alignment: .center, spacing: 8) {
            ReactionBar(store: store, canReact: true)
                .layoutPriority(1)
            Spacer(minLength: 8)
            Button(action: openThread) {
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
                .frame(height: 32)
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

/// One of my photos still on its way, from the copy on this phone (the inset already in
/// it): "Posting…", or "Couldn't post" with Retry once its retries have run out.
struct PendingPostCard: View {
    let post: QueuedPost
    /// Mine, once Social has it.
    let profile: FriendProfile?
    /// "Delete photo" (the caller confirms).
    let onDelete: () -> Void

    @State private var photo: UIImage?

    private var failed: Bool { post.state == .failed }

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
                    } else {
                        AppColors.surface
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    PhotoStampChip(stamp: stamp)
                        .padding(10)
                }
                // Not out yet: a touch dimmer than a posted photo.
                .opacity(failed ? 0.55 : 0.8)
                .clipShape(RoundedRectangle(cornerRadius: PhotoPostCard.photoRadius, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Your photo, \(stamp.spokenText), \(failed ? "couldn't post" : "posting")")
                .accessibilityAddTraits(.isImage)
        }
        .task(id: post.localAssetId) {
            let size = CGSize(width: 360, height: 480)
            for await image in NightPhotoStore.thumbnail(for: post.localAssetId, size: size) {
                photo = image
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Group {
                if let profile {
                    AvatarView(profile: profile, size: PhotoPostCard.avatarSize)
                } else {
                    Circle()
                        .fill(AppColors.surface)
                        .frame(width: PhotoPostCard.avatarSize, height: PhotoPostCard.avatarSize)
                }
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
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
            if failed {
                retryButton
            }
            menu
        }
    }

    private var nameLabel: some View {
        Text("You")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppColors.text)
            .lineLimit(1)
    }

    @ViewBuilder
    private var statusLabel: some View {
        if failed {
            Text("Couldn't post")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppColors.danger)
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

    private var retryButton: some View {
        Button {
            Haptics.shared.play(.selection)
            PhotoPostCenter.shared.retry(post.localAssetId)
        } label: {
            Text("Retry")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppColors.accent)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .overlay { Capsule().strokeBorder(AppColors.accent, lineWidth: 1.5) }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PostPressStyle())
        .accessibilityHint("Tries posting this photo again")
    }

    private var menu: some View {
        Menu {
            Button(role: .destructive, action: onDelete) {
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

/// One of a post's two photos: a spinner while it loads, and if it can't, a quiet
/// placeholder that loads it again on a tap.
private struct PostPhotoImage: View {
    let url: URL
    /// The inset: a smaller spinner and placeholder.
    let small: Bool

    /// Bumped by "Tap to retry": a new identity makes AsyncImage load again.
    @State private var attempt = 0

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            case .failure:
                // The inset is under the swap button: a tap there swaps, and the photo,
                // big now, offers the retry.
                Button {
                    attempt &+= 1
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
            case .empty:
                ZStack {
                    AppColors.surface
                    ProgressView()
                        .controlSize(small ? .small : .regular)
                        .tint(AppColors.textSecondary)
                }
            @unknown default:
                AppColors.surface
            }
        }
        .id(attempt)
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
