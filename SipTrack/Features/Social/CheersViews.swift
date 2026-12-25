import SwiftUI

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
                                         at: NightReview.time(pair.at)))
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
    @Environment(\.clock) private var clock
    @Environment(\.socialServices) private var services
    @State private var shown = false
    /// How long the cover takes to come up: the photos meet once it is in place.
    private static let arrival: Duration = .milliseconds(350)
    /// The two photos meeting, with a bounce.
    private static let meet = Animation.spring(response: 0.5, dampingFraction: 0.7)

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
                Label(Cheers.pairLine(friend: friend, at: NightReview.time(pair.at)),
                      systemImage: "rectangle.stack")
                    .dsText(.footnote, weight: .medium)
                    .foregroundStyle(DSColor.textSecondary)
                    .padding(.horizontal, DSSpacing.m)
                    .frame(minHeight: DSSize.touchTarget)
                    .background(DSColor.surface, in: Capsule())
                VStack(spacing: DSSpacing.s) {
                    Button(cheered ? String(localized: "Cheered") : Cheers.cheersButton(friend: friend), action: onCheers)
                        .contentTransition(.opacity)
                        .buttonStyle(.dsPrimary)
                        .disabled(cheered)
                        .animation(DSMotion.fade, value: cheered)
                    Button("Continue", action: onContinue)
                        .buttonStyle(.dsSecondary)
                }
            }
            .padding(.horizontal, DSSpacing.l)
            .padding(.vertical, DSSpacing.xl)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(DSColor.background.ignoresSafeArea())
        .task {
            try? await clock.sleep(for: Self.arrival)
            guard !Task.isCancelled else { return }
            services.haptic(.success)
            withAnimation(Self.meet) { shown = true }
        }
    }

    /// The two photos meet in the middle, tilted towards each other, with a 🍻 between them;
    /// under Reduce Motion they are there from the start.
    private var photos: some View {
        let met = shown || reduceMotion
        return ZStack {
            PostThumb(post: pair.mine.post, width: DSSize.carouselCardWidth)
                .rotationEffect(.degrees(met ? -8 : -20))
                .offset(x: met ? -DSSpacing.xl * 1.5 : -DSSpacing.xl * 3)
            PostThumb(post: pair.friend.post, width: DSSize.carouselCardWidth)
                .rotationEffect(.degrees(met ? 8 : 20))
                .offset(x: met ? DSSpacing.xl * 1.5 : DSSpacing.xl * 3, y: DSSpacing.l)
            Text(PhotoDoubleTap.reaction.emoji)
                .dsText(.display)
                .scaleEffect(met ? 1.4 : 0.4)
                .offset(y: DSSpacing.xl * 2)
        }
        .frame(height: DSSize.carouselCardWidth * 4 / 3 + DSSpacing.xl * 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your photo and \(pair.friend.profile.username)'s photo")
        .accessibilityAddTraits(.isImage)
    }
}
