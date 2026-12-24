import SwiftUI

/// The four ways out of Nights: Stats, Coach, Goals and Drinks, each in its colour. Four
/// across, or two rows of two at the accessibility text sizes.
struct NightsShortcuts: View {
    private let coachHasNews: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// - Parameter coachHasNews: Coach has a report; its circle carries the amber dot.
    init(coachHasNews: Bool) {
        self.coachHasNews = coachHasNews
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: DSSpacing.m) {
                HStack(alignment: .top, spacing: DSSpacing.xs) {
                    stats
                    coach
                }
                HStack(alignment: .top, spacing: DSSpacing.xs) {
                    goals
                    drinks
                }
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                stats
                coach
                goals
                drinks
            }
        }
    }

    private var stats: some View {
        shortcut(String(localized: "Stats"), systemImage: "chart.bar.fill", tint: DSColor.Section.stats, to: .dashboard)
    }

    private var coach: some View {
        shortcut(String(localized: "Coach"), systemImage: "brain.head.profile", tint: DSColor.Section.coach, to: .coach,
                 hasNews: coachHasNews)
    }

    private var goals: some View {
        shortcut(String(localized: "Goals"), systemImage: "trophy.fill", tint: DSColor.Section.goals, to: .challenges)
    }

    private var drinks: some View {
        shortcut(String(localized: "Drinks"), systemImage: "wineglass.fill", tint: DSColor.Section.drinks, to: .drinks)
    }

    private func shortcut(_ title: String, systemImage: String, tint: Color, to route: Route,
                          hasNews: Bool = false) -> some View {
        NavigationLink(value: route) {
            DSShortcutLabel(title, systemImage: systemImage, tint: tint, hasNews: hasNews)
        }
        .buttonStyle(DSPlainButtonStyle())
        .frame(maxWidth: .infinity)
    }
}
