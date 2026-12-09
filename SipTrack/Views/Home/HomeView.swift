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
                VStack(spacing: 24) {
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

        WeekRing()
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

    private var nightsCarousel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your nights")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                Spacer()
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
                        NavigationLink(value: Route.summary(event.id)) {
                            NightCard(event: event, drinkCount: appState.totalDrinks(for: event.id))
                        }
                        .buttonStyle(HubCardPressStyle())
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
            .frame(height: 168)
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

// MARK: - Week ring

/// The last seven days at a glance: drinks in the middle, the ring filling with the
/// days out. Opens Stats.
private struct WeekRing: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    private var week: (drinks: Int, nights: Int, days: Int) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let from = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let nights = appState.visibleEvents.filter { $0.startTime >= from }
        let drinks = nights.reduce(0) { $0 + appState.totalDrinks(for: $1.id) }
        let days = Set(nights.map { calendar.startOfDay(for: $0.startTime) }).count
        return (drinks, nights.count, days)
    }

    var body: some View {
        let week = week
        NavigationLink(value: Route.dashboard) {
            VStack(spacing: 14) {
                Text("This week")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(AppColors.textSecondary)
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.08), lineWidth: 14)
                    Circle()
                        .trim(from: 0, to: drawn ? CGFloat(week.days) / 7 : 0)
                        .stroke(
                            AngularGradient(colors: [AppColors.accentWarm, AppColors.accent, AppColors.accentWarm],
                                            center: .center),
                            style: StrokeStyle(lineWidth: 14, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(week.drinks)")
                            .font(.system(size: 64, weight: .bold, design: .serif))
                            .foregroundStyle(AppColors.text)
                            .contentTransition(.numericText())
                        Text("\(week.drinks == 1 ? "drink" : "drinks") · \(week.nights) \(week.nights == 1 ? "night" : "nights")")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(AppColors.textSecondary)
                    }
                }
                .frame(width: 200, height: 200)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(HubCardPressStyle())
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.85).delay(0.15)) {
                drawn = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stats. This week: \(week.drinks) drinks over \(week.nights) nights")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Night card

private struct NightCard: View {
    let event: NightEvent
    let drinkCount: Int

    private static let tints = [AppColors.accent, Color(hex: "#9D8CFF"), Color(hex: "#3DBDA7"), Color(hex: "#6B99FF")]

    /// By the night's day, so a card keeps its colour when others are added or deleted.
    private var tint: Color {
        let day = Calendar.current.ordinality(of: .day, in: .era, for: event.startTime) ?? 0
        return Self.tints[day % Self.tints.count]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(AppDates.formatter("EEE d MMM").string(from: event.startTime))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppColors.textSecondary)
            Spacer()
            Text("\(drinkCount)")
                .font(.system(size: 44, weight: .bold, design: .serif))
                .foregroundStyle(tint)
            Text(event.displayName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppColors.text)
                .lineLimit(1)
        }
        .padding(14)
        .frame(width: 136, height: 168, alignment: .leading)
        .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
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
