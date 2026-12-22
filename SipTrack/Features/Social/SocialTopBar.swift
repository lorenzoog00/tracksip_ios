import SwiftUI

/// The feed's top bar, as Instagram's: "Tracksip" (once, never on the photos: 2026-12-17), the
/// live night pill while a night runs (`compact`, the BAC alone, when the row is short) and the
/// bell. Opaque, up under the status bar: the feed never shows through it (it did on 1.0.32).
struct SocialTopBar<Pill: View, Bell: View>: View {
    /// From the bell to the screen's edge: less than the feed's margin when the bell's touch
    /// area reaches past its circle.
    var trailing: CGFloat = DSSpacing.m
    @ViewBuilder let pill: (_ compact: Bool) -> Pill
    @ViewBuilder let bell: () -> Bell

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(compact: false)
            // Still too wide, the pill's own text shrinks: never a second line under the bar.
            row(compact: true)
        }
        .frame(maxWidth: .infinity, minHeight: DSSize.touchTarget)
        .padding(.leading, DSSpacing.m)
        .padding(.trailing, trailing)
        .padding(.top, DSSpacing.xxs)
        .padding(.bottom, DSSpacing.xs)
        .background(DSColor.background.ignoresSafeArea(edges: .top))
    }

    private func row(compact: Bool) -> some View {
        HStack(spacing: DSSpacing.xs) {
            Text(verbatim: "Tracksip").dsText(.title).foregroundStyle(DSColor.textPrimary)
                .lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
            Spacer(minLength: DSSpacing.xs)
            pill(compact)
            Spacer(minLength: DSSpacing.xs)
            bell()
        }
    }
}
