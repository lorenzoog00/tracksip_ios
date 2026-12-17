import SwiftUI
import UIKit

/// One of my photos still on its way, from the copy on this phone (the inset already in it),
/// laid out like a posted one: "Posting…" over the blurred photo, "Waiting to post" with
/// Retry now, "Posted ✓", or "Couldn't post" with Retry once its retries have run out.
struct PendingPostCard: View {
    let post: QueuedPost
    /// Mine, once Social has it.
    let profile: FriendProfile?
    /// It has posted, but the server's answer couldn't be read: this card stands in for the
    /// posted one until the feed brings it.
    var posted = false
    /// The phone has no network: a waiting post says so rather than spin.
    var offline = false
    /// The feed's clock, for a first try that never went (`PendingPostLook.firstTryWindow`).
    var now = Date()
    /// Retry on one that couldn't post; Retry now on one waiting out its back-off.
    var onRetry: () -> Void = {}
    /// "Don't post": stops trying, the photo stays in the night on this phone.
    var onDiscard: () -> Void = {}
    /// "Delete photo" (the screen confirms).
    let onDelete: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.socialServices) private var services
    @State private var photo: UIImage?

    private var stage: PendingPostLook.Stage {
        PendingPostLook.stage(post.state, attempts: post.attempts, posted: posted, offline: offline,
                              takenAt: post.takenAt, now: now)
    }

    private var showsRetry: Bool { stage == .failed || stage == .waiting }

    private var stamp: PhotoStamp {
        PhotoStamp(drinkName: post.drinkName, drinkIcon: post.drinkIcon, drinkNumber: post.drinkNumber, bac: post.bac)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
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
                        DSColor.surface
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    PhotoStampChip(stamp: stamp)
                        .padding(DSSpacing.s)
                }
                .opacity(PendingPostLook.photoOpacity(stage))
                .animation(.easeOut(duration: 0.25), value: stage)
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Your photo, \(stamp.spokenText), \(spokenStage)")
                .accessibilityAddTraits(.isImage)
        }
        .task(id: post.localAssetId) {
            for await image in NightPhotoStore.thumbnail(for: post.localAssetId, size: CGSize(width: 360, height: 480)) {
                photo = image
            }
        }
    }

    /// At accessibility sizes Retry drops under the name, so neither is squeezed.
    private var header: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack(spacing: DSSpacing.s) {
                avatar
                VStack(alignment: .leading, spacing: 0) {
                    Text("You")
                        .dsText(.body, weight: .semibold)
                        .foregroundStyle(DSColor.textPrimary)
                    status
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if showsRetry && !dynamicTypeSize.isAccessibilitySize {
                    retryButton
                }
                menu
            }
            if showsRetry && dynamicTypeSize.isAccessibilitySize {
                retryButton
                    .padding(.leading, DSSize.avatar + DSSpacing.s)
            }
        }
    }

    @ViewBuilder
    private var avatar: some View {
        if let profile {
            DSAvatar(name: profile.username, colorHex: profile.avatarColor, photoURL: profile.photoURL)
        } else {
            Circle()
                .fill(DSColor.surfaceRaised)
                .frame(width: DSSize.avatar, height: DSSize.avatar)
        }
    }

    @ViewBuilder
    private var status: some View {
        switch stage {
        case .failed:
            Text("Couldn't post")
                .dsText(.footnote, weight: .semibold)
                .foregroundStyle(DSColor.danger)
        case .posted:
            Label("Posted", systemImage: "checkmark")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
        case .waiting:
            Text(offline ? "Waiting for network" : "Waiting to post")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
        case .posting:
            HStack(spacing: DSSpacing.xxs) {
                ProgressView()
                    .controlSize(.mini)
                    .tint(DSColor.textSecondary)
                Text("Posting…")
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var spokenStage: String {
        switch stage {
        case .posting: "posting"
        case .waiting: "waiting to post"
        case .posted: "posted"
        case .failed: "couldn't post"
        }
    }

    /// "Retry now" sends every waiting post now (the 5 s spacing still holds).
    private var retryButton: some View {
        Button(stage == .failed ? "Retry" : "Retry now") {
            services.haptic(.selection)
            onRetry()
        }
        .buttonStyle(.dsPill(.primary))
        .fixedSize()
        .accessibilityHint("Tries posting this photo again")
    }

    private var menu: some View {
        Menu {
            if stage == .failed {
                Button("Don't post", action: onDiscard)
            }
            Button("Delete photo", role: .destructive, action: onDelete)
        } label: {
            Image(systemName: "ellipsis")
                .dsText(.body, weight: .semibold)
                .foregroundStyle(DSColor.textSecondary)
                .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More options")
    }
}

/// The photos of nights that are over that couldn't post, folded into one row so they never
/// sit at the top of the feed as full cards: "2 photos didn't post", Retry, and Discard, which
/// stops trying and keeps each photo in its night on this phone.
struct FailedPostsRow: View {
    let posts: [QueuedPost]
    let onRetry: () -> Void
    let onDiscard: () -> Void

    @Environment(\.socialServices) private var services

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DSSpacing.xs) {
                title
                Spacer(minLength: DSSpacing.xs)
                buttons
            }
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                title
                buttons
            }
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    private var title: some View {
        HStack(spacing: DSSpacing.xs) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(DSColor.danger)
                .accessibilityHidden(true)
            Text(FailedPostsCopy.title(count: posts.count))
                .foregroundStyle(DSColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .dsText(.body, weight: .semibold)
        .accessibilityElement(children: .combine)
    }

    /// Side by side when they fit; one under the other at the largest sizes.
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DSSpacing.xs) { retry; discard }
            VStack(alignment: .leading, spacing: DSSpacing.xs) { retry; discard }
        }
    }

    private var retry: some View {
        Button("Retry") {
            services.haptic(.selection)
            onRetry()
        }
        .buttonStyle(.dsPill(.primary))
        .fixedSize()
        .accessibilityHint(posts.count == 1 ? "Tries posting it again" : "Tries posting them again")
    }

    private var discard: some View {
        Button("Discard") {
            services.haptic(.selection)
            onDiscard()
        }
        .buttonStyle(.dsPill)
        .fixedSize()
        .accessibilityHint(posts.count == 1 ? "Stops trying. The photo stays in your night."
                                            : "Stops trying. The photos stay in your nights.")
    }
}
