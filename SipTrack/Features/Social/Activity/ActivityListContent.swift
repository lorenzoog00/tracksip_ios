import SwiftUI
import UIKit

/// The bell's list: who did what and on which photo, newest first. What came in since the
/// bell was last opened sits in "New", on faint gold, the rest in "Earlier". A friend
/// request is answered right on its row. It shows only `ActivityStore.rows`, which leave out
/// anyone blocked, either way.
struct ActivityListContent: View {
    struct Row: Identifiable, Equatable {
        let source: ActivityRow
        let isNew: Bool
        /// The request's sender, up to the two newest reactors with a name, or whoever did it.
        let faces: [FriendProfile]
        let parts: [ActivityText.Part]
        /// "5m"; nil for a request whose date wasn't read.
        let time: String?
        /// The words, then when, in words.
        let spoken: String
        let photo: ActivityPhoto?
        var id: String { source.id }
    }

    struct Actions {
        var open: (ActivityRow) -> Void = { _ in }
        var accept: (PendingRequest) -> Void = { _ in }
        var decline: (PendingRequest) -> Void = { _ in }
    }

    let rows: [Row]
    /// A request push's row: brought into view once, then it pulses.
    var highlightRowId: String?
    var actions = Actions()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clock) private var clock
    /// The request push's row has been brought into view: only ever once.
    @State private var highlighted = false
    /// The row flashing gold, for a moment.
    @State private var pulsingRow: String?

    var body: some View {
        ZStack {
            if rows.isEmpty {
                DSEmptyState(systemImage: "bell", title: String(localized: "No activity yet"),
                             message: String(localized: "Reactions, comments and friend requests show up here."))
                    .frame(maxHeight: .infinity)
            } else {
                list
            }
        }
        .animation(DSMotion.fade, value: rows.isEmpty)
    }

    // MARK: - Rows from the store

    /// The store's rows as the list draws them, "New" first.
    static func rows(_ rows: [ActivityRow], newIds: Set<String>, friends: [FriendProfile], now: Date) -> [Row] {
        let sections = ActivityFeed.split(rows, newIds: newIds)
        return sections.new.map { row(of: $0, isNew: true, friends: friends, now: now) }
            + sections.earlier.map { row(of: $0, isNew: false, friends: friends, now: now) }
    }

    /// What the list moves for: a row that comes, goes, is accepted, or changes its place or words.
    /// Newest first, as in the store: not for its section, taken as the list opens, nor its time.
    static func moves(_ rows: [Row]) -> [String] {
        rows.sorted { ($1.source.at, $0.id) < ($0.source.at, $1.id) }.map { row in
            let accepted = if case .request(_, accepted: true) = row.source { true } else { false }
            return "\(row.id) \(accepted) \(ActivityText.plain(row.source))"
        }
    }

    private static func row(of row: ActivityRow, isNew: Bool, friends: [FriendProfile], now: Date) -> Row {
        let dated = row.at > .distantPast
        let words = ActivityText.plain(row)
        return Row(
            source: row, isNew: isNew,
            faces: people(row, friends: friends),
            parts: ActivityText.parts(row),
            time: dated ? ActivityText.ago(now.timeIntervalSince(row.at)) : nil,
            spoken: dated ? String(localized: "\(words), \(ActivityText.spokenAgo(now.timeIntervalSince(row.at)))") : words,
            photo: { if case .item(let item) = row { item.photo } else { nil } }()
        )
    }

    private static func people(_ row: ActivityRow, friends: [FriendProfile]) -> [FriendProfile] {
        switch row {
        case .request(let request, _):
            return [request.profile]
        case .item(let item):
            guard item.kind == .reaction else {
                return [profile(uid: item.from ?? "", username: item.fromName ?? "", friends: friends)]
            }
            return item.reactors.filter { !$0.username.isEmpty }.prefix(2).map {
                profile(uid: $0.uid, username: $0.username, friends: friends)
            }
        }
    }

    /// Their profile as my friends list has it, photo and all; else just who they are.
    static func profile(uid: String, username: String, friends: [FriendProfile]) -> FriendProfile {
        friends.first(where: { $0.uid == uid })
            ?? FriendProfile(uid: uid, username: username, photoURL: nil, avatarColor: "")
    }

    // MARK: - List

    private var list: some View {
        let new = rows.filter(\.isNew)
        let earlier = rows.filter { !$0.isNew }
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    section(String(localized: "New"), new)
                    section(String(localized: "Earlier"), earlier)
                }
                .padding(.bottom, DSSpacing.m)
                // A declined request leaves, an accepted one says so, a new row comes in.
                .animation(listAnimation, value: Self.moves(rows))
                // "New" is simply there as the list opens, and eases out as it closes.
                .animation(new.isEmpty ? listAnimation : nil, value: new.isEmpty)
            }
            .task(id: highlightRowId) { await highlight(proxy) }
        }
    }

    private var listAnimation: Animation { reduceMotion ? DSMotion.fade : DSMotion.settle }

    @ViewBuilder
    private func section(_ title: String, _ rows: [Row]) -> some View {
        if !rows.isEmpty {
            DSSectionLabel(title)
                .padding(.horizontal, DSSpacing.m)
            ForEach(rows) { row in
                rowView(row).id(row.id)
            }
        }
    }

    /// A row under a finger: see-through, so it reads as `DSColor.surface` on black and a New row stays gold.
    private static let held = DSColor.textPrimary.opacity(0.11)

    /// The row is one button, with a request's answers under it rather than inside it: a
    /// button inside another's label isn't relied on.
    private func rowView(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { actions.open(row.source) } label: { line(row) }
                .buttonStyle(DSListRowButtonStyle(resting: .clear, held: Self.held))
                .accessibilityLabel(row.spoken)
                .accessibilityHint(row.photo == nil ? "Opens their profile" : "Opens the photo")
            if case .request(let request, let accepted) = row.source {
                answers(request, accepted: accepted)
                    .padding(.leading, DSSpacing.m + DSSize.avatar + DSSpacing.s)
                    .padding(.trailing, DSSpacing.m)
                    .padding(.bottom, DSSpacing.s)
            }
        }
        .background {
            ZStack {
                if row.isNew { DSColor.accent.opacity(0.15) }
                DSColor.accent.opacity(pulsingRow == row.id ? 0.3 : 0)
            }
        }
        .overlay(alignment: .leading) {
            if row.isNew {
                // The gold dot at a New row's edge.
                Circle()
                    .fill(DSColor.accent)
                    .frame(width: DSSize.pageDot, height: DSSize.pageDot)
                    .padding(.leading, DSSpacing.xxs)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Who, what and when, and on the right the photo it's about.
    private func line(_ row: Row) -> some View {
        let isRequest = if case .request = row.source { true } else { false }
        return HStack(alignment: isRequest ? .top : .center, spacing: DSSpacing.s) {
            faces(row.faces)
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(Self.words(row.parts))
                    .dsText(.body)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                // Under the words, so a long comment cut at 3 lines never takes it along.
                if let time = row.time {
                    Text(time)
                        .dsText(.footnote, color: DSColor.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let photo = row.photo {
                ActivityThumbnail(photo: photo)
            }
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .contentShape(Rectangle())
    }

    /// One avatar, or the two newest reactors overlapping.
    @ViewBuilder
    private func faces(_ faces: [FriendProfile]) -> some View {
        if faces.count >= 2 {
            ZStack(alignment: .bottomTrailing) {
                avatar(faces[0], size: .small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                avatar(faces[1], size: .small)
                    // A ring of the background, half outside, to part it from the one behind.
                    .background(Circle().stroke(DSColor.background, lineWidth: DSSpacing.xxs))
            }
            .frame(width: DSSize.avatar, height: DSSize.avatar)
        } else if let face = faces.first {
            avatar(face, size: .regular)
        } else {
            Color.clear.frame(width: DSSize.avatar, height: DSSize.avatar)
        }
    }

    private func avatar(_ person: FriendProfile, size: DSAvatar.Size) -> some View {
        DSAvatar(name: person.username, colorHex: person.avatarColor, photoURL: person.photoURL, size: size)
    }

    /// Accept and Decline, the same width; "Friends ✓" once accepted here.
    @ViewBuilder
    private func answers(_ request: PendingRequest, accepted: Bool) -> some View {
        if accepted {
            Text("Friends ✓")
                .dsText(.footnote, weight: .semibold, color: DSColor.textSecondary)
                .padding(.horizontal, DSSpacing.s)
                .frame(minHeight: DSSize.pill)
                .background(DSColor.surfaceRaised, in: Capsule())
                .accessibilityLabel("Friends")
        } else {
            HStack(spacing: DSSpacing.xs) {
                Button { actions.accept(request) } label: { Text("Accept").frame(maxWidth: .infinity) }
                    .buttonStyle(.dsPill(.primary))
                Button { actions.decline(request) } label: { Text("Decline").frame(maxWidth: .infinity) }
                    .buttonStyle(.dsPill)
            }
        }
    }

    /// The row's words, names in bold.
    static func words(_ parts: [ActivityText.Part]) -> AttributedString {
        parts.reduce(into: AttributedString()) { words, part in
            switch part {
            case .name(let name):
                var run = AttributedString(name)
                run.inlinePresentationIntent = .stronglyEmphasized
                words += run
            case .text(let text):
                words += AttributedString(text)
            }
        }
    }

    // MARK: - A request push

    /// Puts the request in the middle once, without a scroll the push would carry sideways,
    /// then it pulses gold once.
    private func highlight(_ proxy: ScrollViewProxy) async {
        guard let rowId = highlightRowId, !highlighted else { return }
        // Once the list has laid the row out.
        await Task.yield()
        guard !Task.isCancelled else { return }
        highlighted = true
        proxy.scrollTo(rowId, anchor: .center)
        // After the push has settled, so it's seen.
        do { try await clock.sleep(for: .milliseconds(450)) } catch { return }
        withAnimation(DSMotion.fade) { pulsingRow = rowId }
        try? await clock.sleep(for: .milliseconds(350))
        withAnimation(DSMotion.fade) { pulsingRow = nil }
    }
}

/// The photo a row is about, small and square: its preview blurred, then the photo fading
/// in over it, loaded the way the feed loads its photos.
private struct ActivityThumbnail: View {
    let photo: ActivityPhoto

    @Environment(\.socialServices) private var services
    @Environment(\.displayScale) private var displayScale
    /// The photo as loaded here, and from where: one that lands for another never shows.
    @State private var loaded: (source: FeedPhotoSource, image: UIImage)?

    /// What the photo is decoded to fill: the square at the screen's scale.
    private var pixels: CGSize {
        CGSize(width: DSSize.touchTarget * displayScale, height: DSSize.touchTarget * displayScale)
    }

    private var source: FeedPhotoSource? {
        photo.thumbURL.map { FeedPhotoSource(url: $0, postedURL: $0) }
    }

    /// As loaded here, else from memory (scrolled back to, or back from a pushed screen), so
    /// one in memory never flashes its preview first.
    private var image: UIImage? {
        guard let source else { return nil }
        if let loaded, loaded.source == source { return loaded.image }
        return services.cachedPhoto(source, pixels)
    }

    var body: some View {
        ZStack {
            // Under the photo while it loads, and while it fades in.
            if let data = photo.preview, let url = photo.thumbURL, let blurred = services.preview(data, url) {
                Image(uiImage: blurred).resizable().scaledToFill()
            }
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .transition(.opacity)
            } else if photo.thumbURL == nil {
                // Nothing to load: a quiet glyph on the surface.
                Image(systemName: "photo")
                    .dsText(.body, weight: .semibold, color: DSColor.textTertiary)
            }
        }
        .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
        .background(DSColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous))
        .task(id: source?.url) { await load() }
        // Off screen it's left to the loader's memory; back on screen it comes from there.
        .onDisappear { loaded = nil }
        .accessibilityHidden(true)
    }

    /// Loads the photo unless it's here already; a failed load leaves the preview.
    private func load() async {
        guard let source, loaded?.source != source, pixels.width >= 1,
              let image = try? await services.loadPhoto(source, pixels), !Task.isCancelled
        else { return }
        withAnimation(DSMotion.fade) { loaded = (source, image) }
    }
}
