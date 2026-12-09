import SwiftUI

/// The header's Settings button: the avatar, or a person glyph before a username. A view
/// of its own so only it, not all of HomeView, redraws on every friends or feed change.
private struct HomeHeaderAvatar: View {
    @EnvironmentObject var friends: FriendsStore

    var body: some View {
        if let me = friends.myProfile {
            AvatarView(profile: me, size: 40)
                .overlay(Circle().stroke(AppColors.border, lineWidth: 1))
        } else {
            ZStack {
                Circle()
                    .fill(AppColors.surfaceTop)
                    .frame(width: 40, height: 40)
                    .overlay(Circle().stroke(AppColors.border, lineWidth: 1))
                Image(systemName: "person.fill")
                    .font(.system(size: 19))
                    .foregroundStyle(AppColors.textSecondary)
            }
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var firebase: FirebaseManager
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appStoreUpdate.dismissedVersion") private var dismissedUpdateVersion = ""
    @State private var availableUpdate: AppStoreUpdate?
    @State private var nextUpdateCheck = Date.distantPast
    @State private var deletingEventId: String? = nil
    /// Nights tapped again in the tab bar at this root: back to the top.
    @State private var scrollPosition = ScrollPosition(edge: .top)
    /// What the night cards show (`NightCardMode`).
    @AppStorage("home.nightCards") private var cardModeRaw = NightCardMode.photos.rawValue

    private var todayString: String {
        AppDates.formatter("EEEE, MMM d").string(from: Date())
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // Background with top ambient glow
            AppColors.background.ignoresSafeArea()
            LinearGradient(
                colors: [AppColors.accent.opacity(0.08), .clear],
                startPoint: .top,
                endPoint: UnitPoint(x: 0.5, y: 0.28)
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 20) {
                    header
                    // The running night first, above the morning check-in and everything
                    // else: its BAC at a glance, one tap to the night.
                    if firebase.isSignedIn, let active = appState.activeEvent {
                        activeNightCard(active)
                    }
                    if let update = availableUpdate, update.version != dismissedUpdateVersion {
                        updateBanner(update)
                            .padding(.horizontal)
                    }
                    if firebase.isSignedIn {
                        signedInContent
                        // Free users always get at least this one slot — the native
                        // cards above need two past nights before they appear.
                        // Never on the signed-out screen: an ad under "Create
                        // Account" competes with the one thing it asks for.
                        BannerAdView()
                            .padding(.horizontal)
                    } else {
                        noAccountContent
                    }
                    Color.clear.frame(height: 8)
                }
                .padding(.top, 4)
            }
            .scrollPosition($scrollPosition)

            if appState.syncFailed {
                syncErrorBanner
            }
        }
        // No navigation bar on this root: the date header is its title, and the tab bar
        // switches tabs.
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: appState.nightsReselect) { _, _ in
            withAnimation(.easeInOut(duration: 0.35)) { scrollPosition.scrollTo(edge: .top) }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active, Date.now >= nextUpdateCheck else { return }
            do {
                let update = try await AppStoreUpdate.check()
                guard !Task.isCancelled else { return }
                availableUpdate = update
                nextUpdateCheck = Date.now.addingTimeInterval(60 * 60)
            } catch {
                guard !Task.isCancelled else { return }
                nextUpdateCheck = Date.now.addingTimeInterval(5 * 60)
            }
        }
        .onChange(of: deletingEventId) { _, id in
            guard let id else { return }
            deletingEventId = nil
            NoticeCenter.shared.show(Notice(
                icon: "trash.fill",
                tone: .danger,
                title: "Delete this night?",
                message: "Every drink, water and snack logged that night goes with it. This can't be undone.",
                actions: [
                    NoticeAction("Delete", kind: .destructive) { appState.deleteEvent(id) },
                    NoticeAction("Cancel", kind: .quiet)
                ]
            ))
        }
    }

    private func updateBanner(_ update: AppStoreUpdate) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.down.app")
                    .font(.title2)
                    .foregroundStyle(AppColors.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Update available")
                        .font(.headline)
                        .foregroundStyle(AppColors.text)
                    Text("Tracksip \(update.version) is available on the App Store.")
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                }
                Spacer(minLength: 0)
                Button {
                    dismissedUpdateVersion = update.version
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppColors.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss this update")
            }
            Link("Update", destination: AppStoreUpdate.productURL)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(AppColors.accent)
                .foregroundStyle(.black)
        }
        .padding(16)
        .premiumCard(tint: AppColors.accent, tintOpacity: 0.08)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(todayString)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(AppColors.textSecondary)
                HomeGreeting()
            }
            Spacer()
            NavigationLink(value: Route.profile) {
                HomeHeaderAvatar()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal)
    }

    // MARK: - Sync error

    @ViewBuilder
    private var syncErrorBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.icloud.fill")
                .foregroundStyle(AppColors.danger)
            Text("Sync failed")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(AppColors.text)
            Spacer()
            Button {
                appState.retrySync()
            } label: {
                Text("Retry")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppColors.accent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(AppColors.surface)
        .overlay(alignment: .top) {
            Rectangle()
                .frame(height: 1)
                .foregroundStyle(AppColors.danger.opacity(0.4))
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// The running night's card, opening the night screen. Starting a night and its camera
    /// are the tab bar's centre button.
    private func activeNightCard(_ active: NightEvent) -> some View {
        NavigationLink(value: Route.event(active.id)) {
            ActiveEventCard(event: active)
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
    }

    // MARK: - Signed-in content

    @ViewBuilder
    private var signedInContent: some View {
        // The morning after: from the night's morning time until the next
        // night starts, for the latest night with no plan yet.
        if let checkInId = appState.morningCheckInEventId() {
            MorningCheckInCard(eventId: checkInId)
                .padding(.horizontal)
        }

        if let userID = appState.currentUserId {
            GettingStartedCard(userID: userID)
                .id(userID)
                .padding(.horizontal)
        }

        PeriodRing()
            .padding(.horizontal)

        if !pastNights.isEmpty {
            nightsCarousel
        } else if appState.activeEvent == nil {
            EmptyNightsState()
        }

        HStack(alignment: .top, spacing: 0) {
            ShortcutButton(title: "Stats", icon: "chart.bar.fill", accent: AppColors.accent,
                           locked: !appState.isPro, destination: .dashboard)
            ShortcutButton(title: "Coach", icon: "brain.head.profile", accent: Color(hex: "#BF5AF2"),
                           locked: !appState.isPro, destination: .coach,
                           flagged: appState.latestWeeklyReport != nil || appState.latestMonthlyReport != nil)
            ShortcutButton(title: "Goals", icon: "trophy.fill", accent: Color(hex: "#E8834A"),
                           locked: !appState.isPro, destination: .challenges)
            // Free: add and edit custom drinks.
            ShortcutButton(title: "Drinks", icon: "wineglass.fill", accent: Color(hex: "#3DBDA7"),
                           locked: false, destination: .drinks)
        }
        .padding(.horizontal)
    }

    /// The running night has its own card above.
    private var pastNights: [NightEvent] {
        appState.visibleEvents.filter { $0.id != appState.activeEvent?.id }
    }

    private var cardMode: Binding<NightCardMode> {
        Binding(get: { NightCardMode(rawValue: cardModeRaw) ?? .photos },
                set: { cardModeRaw = $0.rawValue })
    }

    private var nightsCarousel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Your nights")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                CardModePicker(mode: cardMode)
                NavigationLink(value: Route.calendar) {
                    Text("Calendar")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(AppColors.textSecondary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)

            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(pastNights) { event in
                        NightTile(event: event, mode: cardMode.wrappedValue,
                                  isOnScreen: appState.selectedTab == .home)
                            .contextMenu {
                                Button(role: .destructive) {
                                    deletingEventId = event.id
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            .scrollTransition { content, phase in
                                content
                                    .scaleEffect(phase.isIdentity ? 1 : 0.92)
                                    .opacity(phase.isIdentity ? 1 : 0.6)
                            }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .frame(height: NightTile.size.height)
        }
    }

    // MARK: - Signed-out content

    @ViewBuilder
    private var noAccountContent: some View {
        VStack(spacing: 24) {
            Spacer().frame(height: 24)

            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.system(size: 56))
                .foregroundStyle(AppColors.accent)

            VStack(spacing: 8) {
                Text("Create an account to get started")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(AppColors.text)
                    .multilineTextAlignment(.center)
                Text("Your nights are saved to your account and stay private to you.")
                    .font(.system(size: 17))
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)

            VStack(spacing: 12) {
                NavigationLink(value: Route.auth(signUp: true)) {
                    Text("Create Account")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            LinearGradient(
                                colors: [AppColors.accentWarm, AppColors.accent],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .cornerRadius(14)
                        .shadow(color: AppColors.accent.opacity(0.4), radius: 12, y: 4)
                }
                .buttonStyle(.plain)

                NavigationLink(value: Route.auth(signUp: false)) {
                    Text("Sign In")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(AppColors.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .premiumCard(
                            radius: 14,
                            borderTop: AppColors.accent.opacity(0.4),
                            borderBottom: AppColors.border
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)
        }
    }
}

// MARK: - Active event card

private struct ActiveEventCard: View {
    @EnvironmentObject var appState: AppState
    let event: NightEvent

    private var bac: Double {
        _ = appState.bacTick
        return appState.currentBAC(for: event.id)
    }
    private var stage: IntoxicationStage { IntoxicationStage.stage(for: bac) }
    private var drinkCount: Int { appState.totalDrinks(for: event.id) }
    private var elapsed: String {
        _ = appState.bacTick
        let mins = Int(max(0, -event.startTime.timeIntervalSinceNow) / 60)
        let h = mins / 60; let m = mins % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Stage badge + elapsed
            HStack {
                Text(stage.name.uppercased())
                    .font(.system(size: 12, weight: .bold))
                    .tracking(2.2)
                    .foregroundStyle(stage.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(stage.color.opacity(0.14))
                    .cornerRadius(4)
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(stage.color)
                        .frame(width: 5, height: 5)
                        .scaleEffect(pulse ? 1.6 : 1.0)
                        .animation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true), value: pulse)
                    Text(elapsed)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)

            // BAC — serif, large, no glow orb
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(String(format: "%.3f", bac))
                    .font(.system(size: 58, weight: .bold, design: .serif))
                    .foregroundStyle(stage.color)
                Text("%")
                    .font(.system(size: 24, weight: .medium, design: .serif))
                    .foregroundStyle(stage.color.opacity(0.55))
                    .padding(.bottom, 6)
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)

            // Footer: event name + drink count
            HStack {
                Text(event.displayName)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)
                Spacer()
                HStack(spacing: 4) {
                    Text("\(drinkCount)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(AppColors.text)
                    Text(drinkCount == 1 ? "drink" : "drinks")
                        .font(.system(size: 15))
                        .foregroundStyle(AppColors.textTertiary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppColors.textTertiary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 16)
        }
        .premiumCard(
            radius: 20,
            tint: stage.color,
            tintOpacity: 0.05,
            borderTop: stage.color.opacity(0.35),
            borderBottom: stage.color.opacity(0.05)
        )
        .onAppear { pulse = true }
    }
}

// MARK: - Empty state

private struct EmptyNightsState: View {
    @State private var glow = false

    var body: some View {
        VStack(spacing: 20) {
            Spacer().frame(height: 8)

            ZStack {
                Circle()
                    .fill(AppColors.accent.opacity(glow ? 0.18 : 0.10))
                    .frame(width: 100, height: 100)
                    .animation(.easeInOut(duration: 2).repeatForever(autoreverses: true), value: glow)
                Circle()
                    .fill(AppColors.accentDim)
                    .frame(width: 76, height: 76)
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(AppColors.accent)
            }
            .onAppear { glow = true }

            VStack(spacing: 8) {
                Text("No nights tracked yet")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(AppColors.text)
                Text("Tap the moon below to begin\ntracking your first night.")
                    .font(.system(size: 17))
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }

            Spacer().frame(height: 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal)
        .padding(.vertical, 12)
    }
}

// MARK: - Greeting

/// A view of its own, like the header avatar, so a friends change redraws only this.
private struct HomeGreeting: View {
    @EnvironmentObject var friends: FriendsStore

    private var greeting: String {
        let profile = friends.myProfile
        let first = profile?.name?.split(separator: " ").first.map(String.init)
        guard let who = first ?? profile?.username else { return "Hey" }
        return "Hey, \(who)"
    }

    var body: some View {
        Text(greeting)
            .font(.system(size: 32, weight: .bold, design: .serif))
            .foregroundStyle(AppColors.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

// MARK: - Period ring

/// How far back the Nights ring looks.
nonisolated enum RingPeriod: String, CaseIterable {
    case week, twoWeeks, month, custom

    var title: String {
        switch self {
        case .week: "Week"
        case .twoWeeks: "2 weeks"
        case .month: "Month"
        case .custom: "Custom"
        }
    }

    /// The first and last day counted, both at midnight. The fixed periods end today; a
    /// custom range takes its two days in either order.
    func days(today: Date, customFrom: Date, customTo: Date, calendar: Calendar) -> (from: Date, to: Date) {
        let end = calendar.startOfDay(for: today)
        func back(_ count: Int) -> Date { calendar.date(byAdding: .day, value: -count, to: end) ?? end }
        switch self {
        case .week: return (back(6), end)
        case .twoWeeks: return (back(13), end)
        case .month: return (back(29), end)
        case .custom:
            let a = calendar.startOfDay(for: customFrom)
            let b = calendar.startOfDay(for: customTo)
            return (min(a, b), max(a, b))
        }
    }

    /// The next or previous period, stopping at the ends.
    func stepped(by offset: Int) -> RingPeriod {
        let all = RingPeriod.allCases
        let index = (all.firstIndex(of: self) ?? 0) + offset
        return all[min(all.count - 1, max(0, index))]
    }
}

/// One night's numbers, for the ring.
nonisolated struct NightNumbers: Equatable {
    var drinks = 0
    var calories = 0.0
    var peakBAC = 0.0
}

/// What the Nights ring counts over its period.
nonisolated enum RingMetric: String, CaseIterable {
    case drinks, peakBAC, calories, nights

    /// The menu's choices, without calories for people who have turned them off.
    static func choices(showsCalories: Bool) -> [RingMetric] {
        showsCalories ? allCases : allCases.filter { $0 != .calories }
    }

    /// The stored choice, or drinks when there is none or it is now hidden.
    static func chosen(_ stored: String, showsCalories: Bool) -> RingMetric {
        guard let metric = RingMetric(rawValue: stored),
              choices(showsCalories: showsCalories).contains(metric) else { return .drinks }
        return metric
    }

    /// In the menu.
    var title: String {
        switch self {
        case .drinks: "Drinks"
        case .peakBAC: "Average peak BAC"
        case .calories: "Calories"
        case .nights: "Nights out"
        }
    }

    var icon: String {
        switch self {
        case .drinks: "wineglass.fill"
        case .peakBAC: "gauge.with.needle"
        case .calories: "flame.fill"
        case .nights: "moon.stars.fill"
        }
    }

    /// Over the period's nights. The average peak leaves out nights with no drink.
    func value(of nights: [NightNumbers]) -> Double {
        switch self {
        case .drinks: return Double(nights.reduce(0) { $0 + $1.drinks })
        case .calories: return nights.reduce(0.0) { $0 + $1.calories }
        case .nights: return Double(nights.count)
        case .peakBAC:
            let peaks = nights.map(\.peakBAC).filter { $0 > 0 }
            return peaks.isEmpty ? 0 : peaks.reduce(0, +) / Double(peaks.count)
        }
    }

    /// The number in the middle.
    func formatted(_ value: Double) -> String {
        switch self {
        case .peakBAC: String(format: "%.3f", value)
        case .calories: Int(value.rounded()).formatted()
        case .drinks, .nights: "\(Int(value))"
        }
    }

    /// Under the number: what it counts.
    func unit(_ value: Double) -> String {
        let one = Int(value) == 1
        switch self {
        case .drinks: return one ? "drink" : "drinks"
        case .peakBAC: return "avg peak BAC"
        case .calories: return "calories"
        case .nights: return one ? "night out" : "nights out"
        }
    }

    /// The line under that.
    func detail(nights: Int, days: Int) -> String {
        switch self {
        case .nights: "in \(days) days"
        default: nights == 1 ? "1 night" : "\(nights) nights"
        }
    }
}

/// The chosen number over the chosen period in the middle, the ring filling with the days
/// out. Tap the number to choose what it counts; swipe the ring or use the pills to change
/// the period.
private struct PeriodRing: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("home.ringPeriod") private var stored = RingPeriod.week.rawValue
    @AppStorage("home.ringMetric") private var storedMetric = RingMetric.drinks.rawValue
    @AppStorage("home.ringCustomFrom") private var customFrom = Date().addingTimeInterval(-89 * 86_400).timeIntervalSince1970
    @AppStorage("home.ringCustomTo") private var customTo = Date().timeIntervalSince1970
    @State private var drawn = false
    @State private var picking = false
    @State private var pull: CGFloat = 0
    @Namespace private var pills

    private struct Totals {
        let value: Double
        let nights: Int
        let days: Int
        let share: CGFloat
    }

    private var period: RingPeriod { RingPeriod(rawValue: stored) ?? .week }
    private var metric: RingMetric { RingMetric.chosen(storedMetric, showsCalories: appState.showsCalories) }

    private var range: (from: Date, to: Date) {
        period.days(today: Date(), customFrom: Date(timeIntervalSince1970: customFrom),
                    customTo: Date(timeIntervalSince1970: customTo), calendar: .current)
    }

    private var totals: Totals {
        let calendar = Calendar.current
        let range = range
        let metric = metric
        let nights = appState.visibleEvents.filter {
            let day = calendar.startOfDay(for: $0.startTime)
            return day >= range.from && day <= range.to
        }
        // Only what the chosen number needs: the peak is worked out night by night.
        let numbers = nights.map { night in
            NightNumbers(
                drinks: appState.totalDrinks(for: night.id),
                calories: metric == .calories ? appState.totalCalories(for: night.id) : 0,
                peakBAC: metric == .peakBAC ? appState.peakBAC(for: night) : 0
            )
        }
        let out = Set(nights.map { calendar.startOfDay(for: $0.startTime) }).count
        let length = (calendar.dateComponents([.day], from: range.from, to: range.to).day ?? 0) + 1
        return Totals(value: metric.value(of: numbers), nights: nights.count, days: length,
                      share: CGFloat(out) / CGFloat(max(1, length)))
    }

    private var spring: Animation? {
        reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8)
    }

    var body: some View {
        VStack(spacing: 14) {
            selector
            ring
            if period == .custom {
                Button { picking = true } label: {
                    Label(rangeText, systemImage: "calendar")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(AppColors.accent)
                        .frame(minHeight: 32)
                }
                .buttonStyle(.plain)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.85).delay(0.15)) {
                drawn = true
            }
        }
        .sheet(isPresented: $picking) {
            RangePicker(from: $customFrom, to: $customTo)
        }
    }

    private var rangeText: String {
        let formatter = AppDates.formatter("d MMM")
        return "\(formatter.string(from: range.from)) – \(formatter.string(from: range.to))"
    }

    private var selector: some View {
        HStack(spacing: 2) {
            ForEach(RingPeriod.allCases, id: \.self) { option in
                Button {
                    choose(option)
                    if option == .custom { picking = true }
                } label: {
                    Text(option.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(option == period ? Color.black : AppColors.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if option == period {
                                Capsule()
                                    .fill(AppColors.accent)
                                    .matchedGeometryEffect(id: "pill", in: pills)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == period ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.06), in: Capsule())
    }

    private var ring: some View {
        let totals = totals
        return ZStack {
            Circle()
                .stroke(Color.white.opacity(0.08), lineWidth: 14)
                .accessibilityHidden(true)
            Circle()
                .trim(from: 0, to: drawn ? totals.share : 0)
                .stroke(
                    AngularGradient(colors: [AppColors.accentWarm, AppColors.accent, AppColors.accentWarm],
                                    center: .center),
                    style: StrokeStyle(lineWidth: 14, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .accessibilityHidden(true)
            metricMenu(totals)
        }
        .frame(width: 184, height: 184)
        .offset(x: pull)
        // Sideways only, so a scroll that starts on the ring still scrolls.
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    pull = value.translation.width / 4
                }
                .onEnded { value in
                    withAnimation(spring) { pull = 0 }
                    let width = value.translation.width
                    guard abs(width) > 40, abs(width) > abs(value.translation.height) else { return }
                    choose(period.stepped(by: width < 0 ? 1 : -1))
                }
        )
    }

    /// The number, and what it counts, with a menu to count something else.
    private func metricMenu(_ totals: Totals) -> some View {
        Menu {
            Picker("Show", selection: metricChoice) {
                ForEach(RingMetric.choices(showsCalories: appState.showsCalories), id: \.self) { option in
                    Label(option.title, systemImage: option.icon).tag(option)
                }
            }
        } label: {
            VStack(spacing: 4) {
                Text(metric.formatted(totals.value))
                    .font(.system(size: 56, weight: .bold, design: .serif))
                    .foregroundStyle(AppColors.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText(value: totals.value))
                HStack(spacing: 4) {
                    Text(metric.unit(totals.value))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppColors.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .background(Color.white.opacity(0.08), in: Capsule())
                Text(metric.detail(nights: totals.nights, days: totals.days))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AppColors.textSecondary)
            }
            .frame(maxWidth: 150)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("\(metric.formatted(totals.value)) \(metric.unit(totals.value)), \(metric.detail(nights: totals.nights, days: totals.days)), \(period.title)")
        .accessibilityHint("Chooses what the ring counts")
    }

    private var metricChoice: Binding<RingMetric> {
        Binding(get: { metric }, set: { next in
            guard next != metric else { return }
            Haptics.shared.play(.selection)
            withAnimation(spring) { storedMetric = next.rawValue }
        })
    }

    private func choose(_ next: RingPeriod) {
        guard next != period else { return }
        Haptics.shared.play(.selection)
        withAnimation(spring) { stored = next.rawValue }
    }
}

private struct RangePicker: View {
    @Binding var from: Double
    @Binding var to: Double
    @Environment(\.dismiss) private var dismiss

    private func date(_ value: Binding<Double>) -> Binding<Date> {
        Binding(get: { Date(timeIntervalSince1970: value.wrappedValue) },
                set: { value.wrappedValue = $0.timeIntervalSince1970 })
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("From", selection: date($from), in: ...Date(), displayedComponents: .date)
                DatePicker("To", selection: date($to), in: ...Date(), displayedComponents: .date)
            }
            .navigationTitle("Custom range")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Night cards

/// What the night cards show.
nonisolated enum NightCardMode: String, CaseIterable {
    case photos, stats

    var title: String {
        switch self {
        case .photos: "Photos"
        case .stats: "Stats"
        }
    }
}

/// Photos or Stats, beside "Your nights".
private struct CardModePicker: View {
    @Binding var mode: NightCardMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(NightCardMode.allCases, id: \.self) { option in
                Button {
                    guard option != mode else { return }
                    Haptics.shared.play(.selection)
                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) {
                        mode = option
                    }
                } label: {
                    Text(option.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(option == mode ? Color.black : AppColors.textSecondary)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 34)
                        .background {
                            if option == mode {
                                Capsule()
                                    .fill(AppColors.accent)
                                    .matchedGeometryEffect(id: "mode", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == mode ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.06), in: Capsule())
    }
}

/// One past night in the carousel. Photos: the night's photos, one every 3 seconds, and a
/// tap plays the slideshow; a night with none shows its drinks and opens the night. Stats: a
/// short summary, and a tap opens the night.
private struct NightTile: View {
    @EnvironmentObject var appState: AppState
    let event: NightEvent
    let mode: NightCardMode
    /// False while another tab covers Nights, so the photos hold still.
    let isOnScreen: Bool

    static let size = CGSize(width: 136, height: 168)
    private static let tints = [AppColors.accent, Color(hex: "#9D8CFF"), Color(hex: "#3DBDA7"), Color(hex: "#6B99FF")]

    /// Taken on this phone with the app's camera; nights from elsewhere have none here.
    @State private var photos: [StoryAsset] = []
    /// The photo on show.
    @State private var photoIndex = 0

    /// By the night's day, so a card keeps its colour when others are added or deleted.
    private var tint: Color {
        let day = Calendar.current.ordinality(of: .day, in: .era, for: event.startTime) ?? 0
        return Self.tints[day % Self.tints.count]
    }

    private var showsPhotos: Bool { mode == .photos && !photos.isEmpty }

    private var dateText: String { AppDates.formatter("EEE d MMM").string(from: event.startTime) }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .continuous) }

    var body: some View {
        NavigationLink(value: showsPhotos ? Route.stories(event.id) : Route.summary(event.id)) {
            Group {
                if showsPhotos {
                    photoFace
                } else if mode == .stats {
                    statsFace
                } else {
                    drinksFace
                }
            }
            .frame(width: Self.size.width, height: Self.size.height, alignment: .leading)
            .background(tint.opacity(0.13))
            .clipShape(shape)
            .contentShape(shape)
            .accessibilityElement(children: .combine)
            .accessibilityHint(showsPhotos ? "Plays the night's photos" : "Opens the night")
        }
        .buttonStyle(HubCardPressStyle())
        .task(id: appState.nightPhotoRevision) {
            photos = NightPhotoStore.assets(eventId: event.id)
        }
    }

    private var drinksFace: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(dateText)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppColors.textSecondary)
            Spacer()
            Text("\(appState.totalDrinks(for: event.id))")
                .font(.system(size: 44, weight: .bold, design: .serif))
                .foregroundStyle(tint)
            Text(event.displayName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppColors.text)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var photoFace: some View {
        ZStack {
            NightPhotoReel(photos: photos, size: Self.size, isPlaying: isOnScreen, index: $photoIndex)
            LinearGradient(
                stops: [.init(color: .black.opacity(0.55), location: 0),
                        .init(color: .clear, location: 0.3),
                        .init(color: .clear, location: 0.55),
                        .init(color: .black.opacity(0.75), location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(dateText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text(event.displayName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Label(photos.count == 1 ? "1 photo" : "\(photos.count) photos", systemImage: "photo.on.rectangle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .labelStyle(.titleAndIcon)
                // Which photo is on, as stories show it; past a dozen they'd be too thin.
                if photos.count > 1 && photos.count <= 12 {
                    HStack(spacing: 2) {
                        ForEach(photos.indices, id: \.self) { i in
                            Capsule()
                                .fill(.white.opacity(i <= photoIndex ? 1 : 0.4))
                                .frame(height: 2)
                        }
                    }
                    .padding(.top, 3)
                    .animation(.easeInOut(duration: 0.3), value: photoIndex)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private var statsFace: some View {
        let drinks = appState.totalDrinks(for: event.id)
        let peak = appState.peakBAC(for: event)
        let calories = Int(appState.totalCalories(for: event.id).rounded())
        let minutes = max(0, Int(event.duration / 60))
        return VStack(alignment: .leading, spacing: 0) {
            Text(dateText)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppColors.textSecondary)
            Text(event.displayName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppColors.text)
                .lineLimit(1)
                .padding(.top, 2)
            Spacer(minLength: 6)
            VStack(alignment: .leading, spacing: 4) {
                statLine("\(drinks)", drinks == 1 ? "drink" : "drinks")
                statLine(peak > 0 ? String(format: "%.3f", peak) : "–", "peak BAC")
                if appState.showsCalories { statLine(calories.formatted(), "cal") }
                statLine(minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m", "out")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func statLine(_ value: String, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppColors.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// A night's photos one after another, 3 seconds each, back to the first after the last.
/// Only the photo on show and the next one are in memory.
private struct NightPhotoReel: View {
    let photos: [StoryAsset]
    let size: CGSize
    let isPlaying: Bool
    /// The photo on show; the card draws which one it is.
    @Binding var index: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?

    private struct Reel: Equatable {
        let ids: [String]
        let isPlaying: Bool
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .id(index)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: Reel(ids: photos.map(\.id), isPlaying: isPlaying)) { await play() }
        .accessibilityHidden(true)
    }

    private func play() async {
        guard !photos.isEmpty else {
            image = nil
            return
        }
        if image == nil || index >= photos.count {
            index = 0
            image = await thumbnail(photos[0])
        }
        guard isPlaying, photos.count > 1 else { return }
        while !Task.isCancelled {
            let nextIndex = (index + 1) % photos.count
            // Loaded while the current one is on show.
            async let next = thumbnail(photos[nextIndex])
            try? await Task.sleep(for: .seconds(3))
            let nextImage = await next
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: reduceMotion ? 0.2 : 0.6)) {
                index = nextIndex
                image = nextImage
            }
        }
    }

    private func thumbnail(_ photo: StoryAsset) async -> UIImage? {
        for await image in NightPhotoStore.thumbnail(for: photo.id, size: size) {
            return image
        }
        return nil
    }
}

// MARK: - Shortcut

private struct ShortcutButton: View {
    let title: String
    let icon: String
    let accent: Color
    let locked: Bool
    let destination: Route
    var flagged = false
    @State private var showPaywall = false

    var body: some View {
        Group {
            if locked {
                Button { showPaywall = true } label: { label }
            } else {
                NavigationLink(value: destination) { label }
            }
        }
        .buttonStyle(HubCardPressStyle())
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $showPaywall) {
            ProView(presentation: .modal)
        }
    }

    private var label: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 56, height: 56)
                .background(Circle().fill(Color.white.opacity(0.06)))
                .overlay(alignment: .topTrailing) {
                    if flagged {
                        Circle().fill(accent).frame(width: 10, height: 10)
                    }
                }
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppColors.textSecondary)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - DateFormatter convenience

private extension DateFormatter {
    func then(_ configure: (DateFormatter) -> Void) -> DateFormatter {
        configure(self)
        return self
    }
}
