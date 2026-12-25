import SwiftUI

/// Which page of a carousel is on show, as Instagram's dots under a post: one small dot a page,
/// the current one bright. VoiceOver reads "Photo 2 of 4" (or the `noun` given).
struct DSPageDots: View {
    let count: Int
    let index: Int
    var noun = String(localized: "Photo")

    var body: some View {
        HStack(spacing: DSSpacing.xxs) {
            ForEach(0..<max(count, 0), id: \.self) { page in
                Circle()
                    .fill(page == index ? DSColor.textPrimary : DSColor.textTertiary)
                    .frame(width: DSSize.pageDot, height: DSSize.pageDot)
            }
        }
        // A colour, not a movement: Reduce Motion keeps it.
        .animation(DSMotion.fade, value: index)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(noun) \(index + 1) of \(count)")
    }
}
