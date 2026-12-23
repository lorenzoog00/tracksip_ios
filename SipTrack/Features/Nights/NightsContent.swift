import SwiftUI

/// The Nights screen, the root of its tab: the greeting, whatever needs attention now, the
/// period's ring, the past nights and the four shortcuts; or the way to an account for
/// someone signed out. It lays out what it is given and reads no store, so a test draws it
/// from hand-made values.
///
/// The parts that read the app's state or load photos come in as views: `header`
/// (`NightsHeader`), `notices` (the running night, an update, the morning check-in, getting
/// started; each one a block of the column), `hero` (`NightsPeriodHero`) and `card`
/// (`NightCard` inside its link, at the size given).
struct NightsContent<Header: View, Notices: View, Hero: View, Card: View>: View {
    private let isSignedIn: Bool
    private let nights: [NightEvent]
    private let hasActiveNight: Bool
    @Binding private var cardMode: NightCardMode
    private let coachHasNews: Bool
    private let header: Header
    private let notices: Notices
    private let hero: Hero
    private let card: (NightEvent, CGSize) -> Card

    @ScaledMetric(relativeTo: .subheadline) private var cardWidth: CGFloat = DSSize.carouselCardWidth
    @ScaledMetric(relativeTo: .subheadline) private var cardHeight: CGFloat = DSSize.carouselCardHeight

    /// - Parameters:
    ///   - nights: The finished nights, newest first.
    ///   - hasActiveNight: A night is running; with no finished night either, "No nights
    ///     tracked yet" stays away.
    ///   - cardMode: What the night cards show.
    ///   - coachHasNews: Coach has a report: the amber dot on its shortcut.
    init(isSignedIn: Bool, nights: [NightEvent], hasActiveNight: Bool,
         cardMode: Binding<NightCardMode>, coachHasNews: Bool,
         @ViewBuilder header: () -> Header,
         @ViewBuilder notices: () -> Notices,
         @ViewBuilder hero: () -> Hero,
         @ViewBuilder card: @escaping (NightEvent, CGSize) -> Card) {
        self.isSignedIn = isSignedIn
        self.nights = nights
        self.hasActiveNight = hasActiveNight
        _cardMode = cardMode
        self.coachHasNews = coachHasNews
        self.header = header()
        self.notices = notices()
        self.hero = hero()
        self.card = card
    }

    var body: some View {
        VStack(spacing: DSSpacing.m) {
            header
            notices
            if isSignedIn {
                hero
                nightsSection
                NightsShortcuts(coachHasNews: coachHasNews)
                    .padding(.top, DSSpacing.xs)
            } else {
                AccountPrompt()
            }
        }
        .dsScreenColumn()
    }

    // MARK: - Your nights

    @ViewBuilder
    private var nightsSection: some View {
        if !nights.isEmpty {
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                nightsBar
                carousel
            }
        } else if !hasActiveNight {
            DSEmptyState(systemImage: "moon.stars",
                         title: String(localized: "No nights tracked yet"),
                         message: String(localized: "Tap the moon below to begin tracking your first night."))
        }
    }

    /// "Your nights" with the Photos or Stats switch and the calendar beside it, or under
    /// it when the three don't fit one line.
    private var nightsBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DSSpacing.s) {
                nightsLabel
                Spacer(minLength: 0)
                modeSwitch
                calendarLink
            }
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                nightsLabel
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DSSpacing.s) {
                        modeSwitch
                        Spacer(minLength: 0)
                        calendarLink
                    }
                    VStack(alignment: .leading, spacing: DSSpacing.xs) {
                        modeSwitch
                        calendarLink
                    }
                }
            }
        }
        .padding(.horizontal, DSSpacing.xxs)
    }

    private var nightsLabel: some View {
        Text("Your nights")
            .dsText(.caption, color: DSColor.textSecondary)
            .lineLimit(1)
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
    }

    private var modeSwitch: some View {
        DSSegmentedControl<NightCardMode>(
            selection: $cardMode,
            segments: NightCardMode.allCases.map { (value: $0, title: $0.title) },
            fitsContent: true
        )
    }

    private var calendarLink: some View {
        NavigationLink(value: Route.calendar) {
            Text("Calendar")
                .dsText(.footnote, weight: .medium, color: DSColor.textSecondary)
                .lineLimit(1)
                .fixedSize()
                .dsTouchTarget(height: DSTextStyle.footnote.size)
        }
        .buttonStyle(DSPlainButtonStyle())
    }

    /// The cards run to the screen's edges, past the column's margin.
    private var carousel: some View {
        let size = CGSize(width: min(cardWidth, DSSize.carouselCardMaxWidth), height: cardHeight)
        return ScrollView(.horizontal) {
            LazyHStack(spacing: DSSpacing.s) {
                ForEach(nights) { night in
                    card(night, size)
                        .scrollTransition { content, phase in
                            content
                                .scaleEffect(phase.isIdentity ? 1 : 0.92)
                                .opacity(phase.isIdentity ? 1 : 0.6)
                        }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, DSSpacing.m)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .frame(height: size.height)
        .padding(.horizontal, -DSSpacing.m)
    }
}

/// A tab for someone signed out: what an account brings there, Create Account and Sign In,
/// pushed on the tab's own stack (sign-in pops itself when done). Nights by default: nights
/// are saved to an account.
struct AccountPrompt: View {
    var systemImage = "person.crop.circle.badge.exclamationmark"
    var title = String(localized: "Create an account to get started")
    var message = String(localized: "Your nights are saved to your account and stay private to you.")

    var body: some View {
        DSEmptyState(systemImage: systemImage, title: title, message: message) {
            VStack(spacing: DSSpacing.s) {
                NavigationLink(value: Route.auth(signUp: true)) {
                    Text("Create Account")
                }
                .buttonStyle(.dsPrimary)
                NavigationLink(value: Route.auth(signUp: false)) {
                    Text("Sign In")
                }
                .buttonStyle(.dsSecondary)
            }
        }
    }
}
