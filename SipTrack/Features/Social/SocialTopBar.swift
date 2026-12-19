import SwiftUI

/// "Tracksip", once, at the top of the feed (the owner's call, 2026-12-17): never on the photos.
struct SocialWordmark: View {
    var body: some View {
        Text(verbatim: "Tracksip")
            .dsText(.title)
            .foregroundStyle(DSColor.textPrimary)
            .lineLimit(1)
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
    }
}

/// The feed's top bar, as Instagram's: the wordmark on the left, the bell on the right, and
/// the live night pill between them while a night runs. When the three don't fit in one line
/// (large text), the pill goes under the wordmark and the bell. Opaque, up under the status
/// bar: the feed scrolls under it, never shows through it (it did on 1.0.32, over the first
/// post's name).
struct SocialTopBar<Pill: View, Bell: View>: View {
    /// From the bell to the screen's edge: less than the feed's margin when the bell's touch
    /// area reaches past its circle.
    var trailing: CGFloat = DSSpacing.m
    @ViewBuilder let pill: () -> Pill
    @ViewBuilder let bell: () -> Bell

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DSSpacing.xs) {
                SocialWordmark()
                Spacer(minLength: DSSpacing.xs)
                pill()
                Spacer(minLength: DSSpacing.xs)
                bell()
            }
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                HStack(spacing: DSSpacing.xs) {
                    SocialWordmark()
                    Spacer(minLength: DSSpacing.xs)
                    bell()
                }
                pill()
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: DSSize.touchTarget)
        .padding(.leading, DSSpacing.m)
        .padding(.trailing, trailing)
        .padding(.top, DSSpacing.xxs)
        .padding(.bottom, DSSpacing.xs)
        .background(DSColor.background.ignoresSafeArea(edges: .top))
    }
}
