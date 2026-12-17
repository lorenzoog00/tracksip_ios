import SwiftUI

/// What a shortcut to another part of the app looks like: an icon in a neutral circle with
/// its name under it. It is a label, for a `Button` or a `NavigationLink`; several share a
/// row's width. The amber dot says there is something new behind it that the person has
/// not seen.
///
///     NavigationLink(value: Route.coach) {
///         DSShortcutLabel("Coach", systemImage: "brain.head.profile", hasNews: true)
///     }
///     .buttonStyle(DSPlainButtonStyle())
struct DSShortcutLabel: View {
    private let title: String
    private let systemImage: String
    private let hasNews: Bool

    init(_ title: String, systemImage: String, hasNews: Bool = false) {
        self.title = title
        self.systemImage = systemImage
        self.hasNews = hasNews
    }

    var body: some View {
        VStack(spacing: DSSpacing.xs) {
            Image(systemName: systemImage)
                .dsText(.title, weight: .semibold)
                // The circle is one size, like a navigation bar's button; the name grows.
                .dynamicTypeSize(.large)
                .foregroundStyle(DSColor.textPrimary)
                .frame(width: DSSize.shortcut, height: DSSize.shortcut)
                .background(DSColor.surface, in: Circle())
                .overlay(alignment: .topTrailing) {
                    if hasNews {
                        Circle()
                            .fill(DSColor.accent)
                            .frame(width: DSSize.dot, height: DSSize.dot)
                            .overlay(Circle().strokeBorder(DSColor.background, lineWidth: DSSize.hairline))
                    }
                }
                .accessibilityHidden(true)
            Text(title)
                .dsText(.footnote, weight: .medium)
                .foregroundStyle(DSColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}
