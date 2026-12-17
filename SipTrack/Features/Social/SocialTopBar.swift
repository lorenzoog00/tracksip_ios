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
/// (large text), the pill goes under the wordmark and the bell.
struct SocialTopBar<Pill: View, Bell: View>: View {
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
    }
}
