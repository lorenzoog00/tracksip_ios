import SwiftUI

/// What a shortcut to another part of the app looks like: an icon in its colour, in a
/// neutral circle, with its name under it. It is a label, for a `Button` or a
/// `NavigationLink`; several share a row's width. The amber dot says there is something new
/// behind it that the person has not seen.
///
///     NavigationLink(value: Route.coach) {
///         DSShortcutLabel("Coach", systemImage: "brain.head.profile", tint: DSColor.Section.coach)
///     }
///     .buttonStyle(DSPlainButtonStyle())
struct DSShortcutLabel: View {
    private let title: String
    private let systemImage: String
    private let tint: Color
    private let hasNews: Bool

    init(_ title: String, systemImage: String, tint: Color, hasNews: Bool = false) {
        self.tint = tint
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
                .foregroundStyle(tint)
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
                .dsText(.footnote, weight: .medium, color: DSColor.textSecondary)
                // One line: in Spanish a large "Estadísticas" would break inside the word.
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}
