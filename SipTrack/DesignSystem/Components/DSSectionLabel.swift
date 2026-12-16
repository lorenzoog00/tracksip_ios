import SwiftUI

/// The small label over a list group or a block of a screen, with an optional link at its
/// end ("See all"). It carries its own space above and below, so sections keep one rhythm.
struct DSSectionLabel: View {
    private let title: String
    private let actionTitle: String?
    private let action: (() -> Void)?

    init(_ title: String) {
        self.title = title
        self.actionTitle = nil
        self.action = nil
    }

    init(_ title: String, actionTitle: String, action: @escaping () -> Void) {
        self.title = title
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DSSpacing.xs) {
            Text(title)
                .dsText(.caption)
                .foregroundStyle(DSColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .dsText(.footnote, weight: .medium)
                        .foregroundStyle(DSColor.textSecondary)
                        .dsTouchTarget(height: DSTextStyle.footnote.size)
                }
                .buttonStyle(DSPlainButtonStyle())
            }
        }
        .padding(.horizontal, DSSpacing.xxs)
        .padding(.top, DSSpacing.m)
        .padding(.bottom, DSSpacing.xs)
    }
}
