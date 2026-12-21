import SwiftUI
import UIKit

/// The bell's list: who did what and on which photo, newest first. What came in since the
/// bell was last opened sits in "New", on faint gold, until the list closes; the rest in
/// "Earlier". A row opens its photo (on the comment it was about) or the person's profile,
/// and a friend request is answered right on its row. It shows only `ActivityStore.rows`,
/// which leave out anyone blocked, either way.
struct ActivityView: View {
    /// A request push's sender: their request is brought into view and pulses once.
    let highlightRequestFrom: String?
    /// Handed to the photos opened from here; the list itself never reads it.
    let photoFeed: FeedStore

    @EnvironmentObject private var activity: ActivityStore
    @EnvironmentObject private var friends: FriendsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The photo pushed from its row.
    @State private var openedPhoto: ActivityPhotoTarget?
    /// The profile pushed from a friend row or a request.
    @State private var openedProfile: FriendProfile?
    /// The request push's row has been brought into view: only ever once.
    @State private var highlighted = false
    /// The row flashing gold, for a moment.
    @State private var pulsingRow: String?

    private static let avatarSize: CGFloat = 40
    /// Where a row's words start: its 16 of margin, the 40 pt avatar and the 12 after it.
    private static let textInset: CGFloat = 68

    init(highlightRequestFrom: String? = nil, photoFeed: FeedStore) {
        self.highlightRequestFrom = highlightRequestFrom
        self.photoFeed = photoFeed
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if activity.rows.isEmpty {
                emptyList
            } else {
                list(now: context.date)
            }
        }
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationDestination(isPresented: openedPhotoBinding) {
            // It keeps clear of the tab bar itself.
            if let openedPhoto {
                ActivityPhotoView(target: openedPhoto, photoFeed: photoFeed)
            }
        }
        .navigationDestination(isPresented: openedProfileBinding) {
            if let openedProfile {
                FriendProfileScreen(profile: openedProfile)
                    .endsAboveAppTabBar()
            }
        }
        .onAppear { activity.beginViewing() }
        .onDisappear {
            // Under a photo or profile pushed from here the list is still open, so "New"
            // is still there on the way back.
            guard openedPhoto == nil, openedProfile == nil else { return }
            activity.endViewing()
        }
        .endsAboveAppTabBar()
    }

    // MARK: - List

    private var listAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.25)
    }

    private func list(now: Date) -> some View {
        let sections = ActivityFeed.split(activity.rows, newIds: activity.newIds)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !sections.new.isEmpty {
                        sectionHeader("New")
                        ForEach(sections.new) { row in
                            rowView(row, isNew: true, now: now)
                                .id(row.id)
                        }
                    }
                    if !sections.earlier.isEmpty {
                        sectionHeader("Earlier")
                        ForEach(sections.earlier) { row in
                            rowView(row, isNew: false, now: now)
                                .id(row.id)
                        }
                    }
                }
                .padding(.bottom, 16)
                // A declined request leaves, an accepted one says so, a new row comes in.
                .animation(listAnimation, value: activity.rows)
            }
            // A request push's row, once it's listed: brought into view, then it pulses.
            .task(id: highlightRowId) { await highlight(proxy) }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(AppColors.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Rows

    /// The row is one button, with a request's answers under it rather than inside it: a
    /// button inside another's label isn't relied on.
    private func rowView(_ row: ActivityRow, isNew: Bool, now: Date) -> some View {
        let hint = Self.photo(of: row) == nil ? "Opens their profile" : "Opens the photo"
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                open(row)
            } label: {
                rowLine(row, now: now)
            }
            .buttonStyle(ActivityRowPressStyle())
            .accessibilityLabel(Self.spokenLine(row, now: now))
            .accessibilityHint(hint)
            if case .request(let request, let accepted) = row {
                requestAnswers(request, accepted: accepted)
                    .padding(.leading, Self.textInset)
                    .padding(.trailing, 16)
                    .padding(.bottom, 12)
            }
        }
        .background {
            rowBackground(row.id, isNew: isNew)
        }
        .overlay(alignment: .leading) {
            if isNew { newDot }
        }
    }

    /// Who, what and when, and on the right the photo it's about.
    private func rowLine(_ row: ActivityRow, now: Date) -> some View {
        HStack(alignment: Self.isRequest(row) ? .top : .center, spacing: 12) {
            avatar(row)
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.line(row))
                    .font(.subheadline)
                    .foregroundStyle(AppColors.text)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                // Under the words, so a long comment cut at 3 lines never takes it along.
                if let time = Self.time(row, now: now) {
                    Text(time)
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let photo = Self.photo(of: row) {
                ActivityThumbnail(photo: photo)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    /// One avatar, or the two newest reactors overlapping.
    @ViewBuilder
    private func avatar(_ row: ActivityRow) -> some View {
        let faces = people(row)
        if faces.count >= 2 {
            ZStack(alignment: .topLeading) {
                avatar(faces[0], size: .small)
                avatar(faces[1], size: .small)
                    .padding(2)
                    .background(Circle().fill(AppColors.background))
                    .offset(x: 8, y: 8)
            }
            .frame(width: Self.avatarSize, height: Self.avatarSize, alignment: .topLeading)
        } else if let face = faces.first {
            avatar(face, size: .regular)
        } else {
            Color.clear
                .frame(width: Self.avatarSize, height: Self.avatarSize)
        }
    }

    private func avatar(_ profile: FriendProfile, size: DSAvatar.Size) -> some View {
        DSAvatar(name: profile.username, colorHex: profile.avatarColor, photoURL: profile.photoURL, size: size)
    }

    /// Who a row shows: the request's sender, up to the two newest reactors with a name, or
    /// whoever did it.
    private func people(_ row: ActivityRow) -> [FriendProfile] {
        switch row {
        case .request(let request, _):
            return [request.profile]
        case .item(let item):
            guard item.kind == .reaction else {
                return [profile(uid: item.from ?? "", username: item.fromName ?? "")]
            }
            return item.reactors.filter { !$0.username.isEmpty }.prefix(2).map {
                profile(uid: $0.uid, username: $0.username)
            }
        }
    }

    /// Their profile as my friends list has it, photo and all; else just who they are.
    private func profile(uid: String, username: String) -> FriendProfile {
        friends.friends.first(where: { $0.uid == uid })
            ?? FriendProfile(uid: uid, username: username, photoURL: nil, avatarColor: "")
    }

    /// New rows on faint gold; the request a push opened on flashes brighter, once.
    private func rowBackground(_ rowId: String, isNew: Bool) -> some View {
        ZStack {
            if isNew { AppColors.accentDim }
            AppColors.accentGlow.opacity(pulsingRow == rowId ? 1 : 0)
        }
    }

    /// The gold dot at a New row's edge, as in the mockup.
    private var newDot: some View {
        Circle()
            .fill(AppColors.accent)
            .frame(width: 5, height: 5)
            .padding(.leading, 6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: - Requests

    /// Accept and Decline, the same width; "Friends ✓" once accepted here. Both change the
    /// row at once (a declined one goes) and put it back if the call fails.
    @ViewBuilder
    private func requestAnswers(_ request: PendingRequest, accepted: Bool) -> some View {
        if accepted {
            Text("Friends ✓")
                .font(.subheadline.weight(.semibold))
                .fixedSize()
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(AppColors.textSecondary)
                .background(AppColors.border)
                .clipShape(Capsule())
                .accessibilityLabel("Friends")
        } else {
            HStack(spacing: 8) {
                Button {
                    Task { await activity.accept(request) }
                } label: {
                    answerLabel("Accept", foreground: Color.black, background: AppColors.accent)
                }
                Button {
                    Task { await activity.decline(request) }
                } label: {
                    answerLabel("Decline", foreground: AppColors.text, background: AppColors.border)
                }
            }
            .buttonStyle(.borderless)
        }
    }

    private func answerLabel(_ title: String, foreground: Color, background: Color) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .fixedSize()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .foregroundStyle(foreground)
            .background(background)
            .clipShape(Capsule())
    }

    // MARK: - Taps

    /// A photo row opens the photo, on the comment it was about; any other row, the person.
    /// Either way the row counts as opened.
    private func open(_ row: ActivityRow) {
        switch row {
        case .item(let item):
            activity.markOpened(item.id)
            if let photo = item.photo {
                openedPhoto = ActivityPhotoTarget(
                    key: photo.key,
                    ownerName: photo.ownerName,
                    // A reaction row marks no comment.
                    commentId: item.kind == .reaction ? nil : item.commentId,
                    itemId: item.id
                )
            } else if let from = item.from {
                openedProfile = profile(uid: from, username: item.fromName ?? "")
            }
        case .request(let request, _):
            openedProfile = friends.friends.first(where: { $0.uid == request.profile.uid }) ?? request.profile
        }
    }

    private var openedPhotoBinding: Binding<Bool> {
        Binding(get: { openedPhoto != nil }, set: { if !$0 { openedPhoto = nil } })
    }

    private var openedProfileBinding: Binding<Bool> {
        Binding(get: { openedProfile != nil }, set: { if !$0 { openedProfile = nil } })
    }

    // MARK: - A request push

    /// `highlightRequestFrom`'s request row, once it's listed.
    private var highlightRowId: String? {
        guard let highlightRequestFrom else { return nil }
        return ActivityFeed.requestRowId(in: activity.rows, username: highlightRequestFrom)
    }

    /// Brings the request to the middle once, then it pulses gold once. Under Reduce Motion
    /// it's only brought into view, without moving there.
    private func highlight(_ proxy: ScrollViewProxy) async {
        guard let rowId = highlightRowId, !highlighted else { return }
        // Once the list has laid the row out.
        await Task.yield()
        guard !Task.isCancelled else { return }
        highlighted = true
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
            proxy.scrollTo(rowId, anchor: .center)
        }
        guard !reduceMotion else { return }
        // After the scroll and the push have settled, so it's seen.
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.3)) { pulsingRow = rowId }
        try? await Task.sleep(for: .milliseconds(350))
        withAnimation(.easeInOut(duration: 0.3)) { pulsingRow = nil }
    }

    // MARK: - Nothing yet

    private var emptyList: some View {
        VStack(spacing: 10) {
            Image(systemName: "bell")
                .font(.system(size: 44))
                .foregroundStyle(AppColors.textTertiary)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text("No activity yet")
                .font(.headline)
                .foregroundStyle(AppColors.text)
            Text("Reactions, comments and friend requests show up here.")
                .font(.subheadline)
                .foregroundStyle(AppColors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Words

    /// The row's words, names in bold.
    private static func line(_ row: ActivityRow) -> AttributedString {
        var words = AttributedString()
        for part in ActivityText.parts(row) {
            switch part {
            case .name(let name):
                var run = AttributedString(name)
                run.font = Font.subheadline.weight(.semibold)
                words += run
            case .text(let text):
                words += AttributedString(text)
            }
        }
        return words
    }

    /// How long ago, short. None for a request whose date wasn't read: it sits at
    /// `.distantPast`, where the time would only be a meaningless number of weeks.
    private static func time(_ row: ActivityRow, now: Date) -> String? {
        guard row.at > .distantPast else { return nil }
        return ActivityText.ago(now.timeIntervalSince(row.at))
    }

    /// What VoiceOver reads: the words, then when, in words.
    private static func spokenLine(_ row: ActivityRow, now: Date) -> String {
        let words = ActivityText.plain(row)
        guard row.at > .distantPast else { return words }
        return "\(words), \(ActivityText.spokenAgo(now.timeIntervalSince(row.at)))"
    }

    private static func photo(of row: ActivityRow) -> ActivityPhoto? {
        if case .item(let item) = row { return item.photo }
        return nil
    }

    private static func isRequest(_ row: ActivityRow) -> Bool {
        if case .request = row { return true }
        return false
    }
}

// MARK: - The bell

/// The bell at the right of Social's top row (`LiveNightPillSlot`), opening this list: a
/// round glass button with what came in since it was last opened, in red at its corner. When
/// something new arrives it rings: the bell swings and the count pops, neither under Reduce
/// Motion. It never vibrates: nothing the user did rang it.
struct ActivityBellButton: View {
    /// The glass circle.
    static let diameter: CGFloat = 36
    /// The touch area round it.
    static let touchSize: CGFloat = 44

    let action: () -> Void

    @EnvironmentObject private var activity: ActivityStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(action: @escaping () -> Void) {
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            ActivityBellFace(count: activity.unseenCount, rings: activity.arrivals,
                             reduceMotion: reduceMotion)
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel(ActivityText.bellLabel(activity.unseenCount))
        // The glyph keeps its size at every text size, as the tab bar's icons do.
        .accessibilityShowsLargeContentViewer {
            Label(ActivityText.bellLabel(activity.unseenCount), systemImage: "bell.fill")
        }
    }
}

/// The bell as drawn, from what it is given: the glyph in its glass circle, the count at its
/// top right, and the ring each time `rings` changes. The bell swings from its top, ±14°
/// dying away over 0.6 s, and the count goes 1 → 1.25 → 1; both stay still under Reduce
/// Motion.
private struct ActivityBellFace: View {
    let count: Int
    /// `ActivityStore.arrivals`: +1 for each ring.
    let rings: Int
    let reduceMotion: Bool

    /// The bell's tilt in degrees, and the count's scale.
    private nonisolated struct Ring {
        var angle: Double = 0
        var scale: CGFloat = 1
    }

    var body: some View {
        Image(systemName: "bell.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(AppColors.text)
            .keyframeAnimator(initialValue: Ring(), trigger: rings) { bell, ring in
                bell.rotationEffect(.degrees(ring.angle), anchor: .top)
            } keyframes: { _ in
                KeyframeTrack(\.angle) {
                    LinearKeyframe(reduceMotion ? 0 : 14, duration: 0.1, timingCurve: .easeOut)
                    LinearKeyframe(reduceMotion ? 0 : -14, duration: 0.15, timingCurve: .easeInOut)
                    LinearKeyframe(reduceMotion ? 0 : 7, duration: 0.13, timingCurve: .easeInOut)
                    LinearKeyframe(reduceMotion ? 0 : -3, duration: 0.11, timingCurve: .easeInOut)
                    LinearKeyframe(0, duration: 0.11, timingCurve: .easeInOut)
                }
            }
            .frame(width: ActivityBellButton.diameter, height: ActivityBellButton.diameter)
            .modifier(AppTabBarMaterial())
            .overlay(alignment: .topTrailing) {
                // On the overlay, which is always there, so the count that arrives with the
                // ring pops too.
                badge
                    .keyframeAnimator(initialValue: Ring(), trigger: rings) { content, ring in
                        content.scaleEffect(ring.scale)
                    } keyframes: { _ in
                        KeyframeTrack(\.scale) {
                            LinearKeyframe(reduceMotion ? 1 : 1.25, duration: 0.15, timingCurve: .easeOut)
                            LinearKeyframe(1, duration: 0.25, timingCurve: .easeInOut)
                        }
                    }
                    .offset(x: 6, y: -4)
            }
            .frame(width: ActivityBellButton.touchSize, height: ActivityBellButton.touchSize)
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private var badge: some View {
        if count > 0 {
            ActivityBadge(count: count)
        }
    }
}

/// The red count of what's new, "99+" past 99: on the bell, and on Social's tab in the bar,
/// alike.
struct ActivityBadge: View {
    let count: Int

    var body: some View {
        Text(ActivityFeed.badgeText(count))
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 4)
            .frame(minWidth: 17, minHeight: 17)
            .background(AppColors.danger, in: Capsule())
    }
}

/// A row of the list: lights up while pressed, like a table row.
private struct ActivityRowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.white.opacity(0.06) : Color.clear)
    }
}

/// The photo a row is about, small and square: its preview blurred, then the photo fading
/// in over it (simply there under Reduce Motion), loaded as the feed loads its photos.
private struct ActivityThumbnail: View {
    let photo: ActivityPhoto

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The photo as loaded here, and for which key: one that lands for another never shows.
    @State private var loaded: Loaded?

    private struct Loaded {
        let key: String
        let image: UIImage
    }

    static let side: CGFloat = 44

    /// What the photo is decoded to fill: the square at the screen's scale.
    private var pixels: CGSize {
        CGSize(width: Self.side * displayScale, height: Self.side * displayScale)
    }

    /// What it's loaded and kept under; nil with no photo to load.
    private var key: String? {
        photo.thumbURL.map { FeedPhotoLoader.key($0, pixels: pixels) }
    }

    /// The photo: as loaded here, else from memory (scrolled back to, or back from a pushed
    /// screen), so one in memory never flashes its preview first.
    private var image: UIImage? {
        guard let url = photo.thumbURL else { return nil }
        if let loaded, loaded.key == key { return loaded.image }
        return FeedPhotoLoader.shared.cachedImage(for: url, pixels: pixels)
    }

    /// The row's preview, decoded and blurred once, then from memory.
    private var preview: UIImage? {
        guard let data = photo.preview, let url = photo.thumbURL else { return nil }
        return FeedPhotoLoader.shared.previewImage(data, for: url)
    }

    var body: some View {
        let shown = image
        let blurred = preview
        ZStack {
            // Under the photo while it loads, and while it fades in.
            if let blurred {
                Image(uiImage: blurred)
                    .resizable()
                    .scaledToFill()
            }
            if let shown {
                Image(uiImage: shown)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else if photo.thumbURL == nil {
                // Nothing to load: a quiet glyph on the surface.
                Image(systemName: "photo")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppColors.textTertiary)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .background(AppColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: key) { await load() }
        .onDisappear {
            // Off screen it's left to the loader's memory; back on screen it comes from there.
            loaded = nil
        }
        .accessibilityHidden(true)
    }

    /// Loads the photo unless it's here already. It fades in over 0.2 s, or is simply there
    /// under Reduce Motion; a failed load leaves the preview.
    private func load() async {
        guard let url = photo.thumbURL, let key, loaded?.key != key,
              pixels.width >= 1, pixels.height >= 1
        else { return }
        guard let image = try? await FeedPhotoLoader.shared.image(for: url, pixels: pixels),
              !Task.isCancelled
        else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            loaded = Loaded(key: key, image: image)
        }
    }
}
