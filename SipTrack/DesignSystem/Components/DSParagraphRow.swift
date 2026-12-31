import SwiftUI

/// One paragraph in a `DSListGroup`: an icon, a heading and the text in full.
struct DSParagraphRow: View {
    let icon: String
    let title: String
    let text: String
    /// The icon in red: the disclaimer's line about driving.
    var danger = false

    var body: some View {
        HStack(alignment: .top, spacing: DSSpacing.s) {
            DSIconTile(systemName: icon, tint: danger ? DSColor.danger : nil)
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(title)
                    .dsText(.body, weight: .semibold, color: DSColor.textPrimary)
                Text(text)
                    .dsText(.body, color: DSColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .dsInset()
        .accessibilityElement(children: .combine)
    }
}
