import SwiftUI

/// "leo is out too · Post a photo at the same time and you cheers": above the posts while I'm
/// out and a friend is too. It opens the camera.
struct OutTooCard: View {
    let friend: FriendProfile
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DSSpacing.s) {
                Text(PhotoDoubleTap.reaction.emoji)
                    .dsText(.title)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(Cheers.outToo(friend.username))
                        .dsText(.body, weight: .semibold)
                        .foregroundStyle(DSColor.textPrimary)
                    Text(Cheers.outTooLine)
                        .dsText(.footnote)
                        .foregroundStyle(DSColor.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DSSpacing.xs)
                Image(systemName: "chevron.right")
                    .dsText(.footnote, weight: .semibold)
                    .foregroundStyle(DSColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.s)
            .frame(minHeight: DSSize.row)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the camera")
    }
}

/// A ¡Salud! in the feed, above the newer of its two posts: both photos side by side and
/// "You and leo · cheers at 23:50". It opens the friend's photo.
struct CheersPairRow: View {
    let pair: CheersPair
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DSSpacing.s) {
                ZStack {
                    PostThumb(post: pair.mine.post, width: DSSize.avatar)
                        .rotationEffect(.degrees(-6))
                        .offset(x: -DSSpacing.xs)
                    PostThumb(post: pair.friend.post, width: DSSize.avatar)
                        .rotationEffect(.degrees(6))
                        .offset(x: DSSpacing.s)
                }
                .frame(width: DSSize.avatarLarge + DSSpacing.s)
                VStack(alignment: .leading, spacing: 0) {
                    Text(Cheers.pairLine(friend: pair.friend.profile.username,
                                         at: pair.at.formatted(date: .omitted, time: .shortened)))
                        .dsText(.body, weight: .semibold)
                        .foregroundStyle(DSColor.textPrimary)
                    Text("Posted at the same time")
                        .dsText(.footnote)
                        .foregroundStyle(DSColor.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(PhotoDoubleTap.reaction.emoji)
                    .dsText(.title)
                    .accessibilityHidden(true)
            }
            .padding(DSSpacing.s)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens \(pair.friend.profile.username)'s photo")
    }
}

/// The ¡Salud! moment, full screen: my photo and a friend's, taken minutes apart, side by
/// side. Its button puts a 🍻 on the friend's photo; the pair shows together in the feed.
/// It rewards posting at the same time, never drinking.
struct CheersScreen: View {
    let pair: CheersPair
    /// The friend's photo has my 🍻 already: the button says so and does nothing more.
    var cheered = false
    let onCheers: () -> Void
    let onContinue: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        let friend = pair.friend.profile.username
        ScrollView {
            VStack(spacing: DSSpacing.l) {
                Text("¡Salud!")
                    .dsText(.caption)
                    .foregroundStyle(DSColor.textSecondary)
                    .accessibilityHidden(true)
                photos
                VStack(spacing: DSSpacing.xs) {
                    Text(Cheers.title(friend: friend))
                        .dsText(.largeTitle)
                        .foregroundStyle(DSColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(Cheers.apartLine(pair.apart))
                        .dsText(.body)
                        .foregroundStyle(DSColor.textSecondary)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                Label(Cheers.pairLine(friend: friend, at: pair.at.formatted(date: .omitted, time: .shortened)),
                      systemImage: "rectangle.stack")
                    .dsText(.footnote, weight: .medium)
                    .foregroundStyle(DSColor.textSecondary)
                    .padding(.horizontal, DSSpacing.m)
                    .frame(minHeight: DSSize.touchTarget)
                    .background(DSColor.surface, in: Capsule())
                VStack(spacing: DSSpacing.s) {
                    Button(cheered ? "Cheered" : Cheers.cheersButton(friend: friend), action: onCheers)
                        .buttonStyle(.dsPrimary)
                        .disabled(cheered)
                    Button("Continue", action: onContinue)
                        .buttonStyle(.dsSecondary)
                }
            }
            .padding(.horizontal, DSSpacing.l)
            .padding(.vertical, DSSpacing.xl)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(DSColor.background.ignoresSafeArea())
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.7)) { shown = true }
        }
    }

    /// The two photos meet in the middle, tilted towards each other, with a 🍻 between them.
    private var photos: some View {
        ZStack {
            PostThumb(post: pair.mine.post, width: DSSize.carouselCardWidth)
                .rotationEffect(.degrees(shown ? -8 : -20))
                .offset(x: shown ? -DSSpacing.xl * 1.5 : -DSSpacing.xl * 3)
            PostThumb(post: pair.friend.post, width: DSSize.carouselCardWidth)
                .rotationEffect(.degrees(shown ? 8 : 20))
                .offset(x: shown ? DSSpacing.xl * 1.5 : DSSpacing.xl * 3, y: DSSpacing.l)
            Text(PhotoDoubleTap.reaction.emoji)
                .dsText(.display)
                .scaleEffect(shown ? 1.4 : 0.4)
                .offset(y: DSSpacing.xl * 2)
        }
        .frame(height: DSSize.carouselCardWidth * 4 / 3 + DSSpacing.xl * 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your photo and \(pair.friend.profile.username)'s photo")
        .accessibilityAddTraits(.isImage)
    }
}
