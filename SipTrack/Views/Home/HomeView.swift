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
    @State private var showCreateEvent = false
    @State private var deletingEventId: String? = nil

    private var dayString: String {
        let df = AppDates.formatter("EEEE")
        return df.string(from: Date()).uppercased()
    }
    private var dateNumberString: String {
        let df = DateFormatter(); df.dateFormat = "d"
        return df.string(from: Date())
    }
    private var monthYearString: String {
        let df = AppDates.formatter("MMMM yyyy")
        return df.string(from: Date())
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
                    Color.clear.frame(height: 90)
                }
                .padding(.top, 4)
            }

            if firebase.isSignedIn {
                fab
            }

            if appState.syncFailed {
                syncErrorBanner
            }
        }
        // The bar is shown only to hold the Home | Social switch; it stays clear
        // so the ambient glow and the date header read as before.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { AppTabSwitcher() }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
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
        .sheet(isPresented: $showCreateEvent) {
            CreateEventView()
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
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                Text(dayString)
                    .font(.system(size: 14, weight: .semibold))
                    .tracking(2.5)
                    .foregroundStyle(AppColors.textTertiary)
                Text(dateNumberString)
                    .font(.system(size: 54, weight: .bold, design: .serif))
                    .foregroundStyle(AppColors.text)
                    .padding(.top, -2)
                Text(monthYearString)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(AppColors.textSecondary)
                    .padding(.top, -6)
            }
            Spacer()
            NavigationLink(value: Route.profile) {
                HomeHeaderAvatar()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            .padding(.top, 4)
        }
        .padding(.horizontal)
    }

    // MARK: - FAB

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

    @ViewBuilder
    private var fab: some View {
        if let active = appState.activeEvent {
            NavigationLink(value: Route.event(active.id)) {
                fabLabel(title: "View Active Night", icon: "arrow.up.right")
            }
            .buttonStyle(.plain)
            .padding(.bottom, 32)
        } else {
            Button { showCreateEvent = true } label: {
                fabLabel(title: "Start New Night", icon: "plus")
            }
            .padding(.bottom, 32)
        }
    }

    private func fabLabel(title: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
            Text(title)
                .font(.system(size: 18, weight: .semibold))
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
        .background(
            LinearGradient(
                colors: [AppColors.accentWarm, AppColors.accent],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .cornerRadius(30)
        .shadow(color: AppColors.accent.opacity(0.55), radius: 16, y: 6)
        .shadow(color: AppColors.accent.opacity(0.18), radius: 36, y: 10)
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

        if let active = appState.activeEvent {
            NavigationLink(value: Route.event(active.id)) {
                ActiveEventCard(event: active)
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
        }

        if let userID = appState.currentUserId {
            GettingStartedCard(userID: userID)
                .id(userID)
                .padding(.horizontal)
        }

        // YOUR DATA group
        FeatureSectionHeader(label: "YOUR DATA", accentColor: Color(hex: "#6B99FF"))
            .padding(.horizontal)

        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            FeatureCard(
                title: "Stats",
                icon: "chart.bar.fill",
                accent: AppColors.accent,
                locked: !appState.isPro,
                destination: .dashboard
            ) { StatsCardPreview() }

            FeatureCard(
                title: "Calendar",
                icon: "calendar",
                accent: Color(hex: "#6B99FF"),
                locked: !appState.isPro,
                destination: .calendar
            ) { CalendarDotsPreview() }
        }
        .padding(.horizontal)

        // GROW group
        FeatureSectionHeader(label: "GROW", accentColor: Color(hex: "#BF5AF2"))
            .padding(.horizontal)

        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            FeatureCard(
                title: "AI Coach",
                icon: "brain.head.profile",
                accent: Color(hex: "#BF5AF2"),
                locked: !appState.isPro,
                destination: .coach
            ) { CoachCardPreview() }

            FeatureCard(
                title: "Challenges",
                icon: "trophy.fill",
                accent: Color(hex: "#E8834A"),
                locked: !appState.isPro,
                destination: .challenges
            ) { ChallengesCardPreview() }
        }
        .padding(.horizontal)

        // Drinks — full-width catalog pill (free: add/edit custom drinks)
        FeatureCardWide(
            title: "Drinks",
            subtitle: "Manage your drink catalog",
            icon: "wineglass.fill",
            accent: Color(hex: "#3DBDA7"),
            locked: false,
            destination: .drinks,
            count: appState.allDrinkTypes.count,
            countLabel: "types"
        )
        .padding(.horizontal)

        // Past nights section
        if !appState.visibleEvents.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("PAST NIGHTS")
                        .font(.system(size: 13, weight: .semibold))
                        .tracking(1.4)
                        .foregroundStyle(AppColors.textTertiary)
                    Rectangle()
                        .fill(AppColors.border)
                        .frame(height: 0.5)
                }
                .padding(.horizontal)

                ForEach(Array(appState.visibleEvents.enumerated()), id: \.element.id) { index, event in
                    if index % 2 == 1 && !appState.isPro {
                        NativeAdCardView()
                            .padding(.horizontal)
                    }
                    NavigationLink(value: Route.summary(event.id)) {
                        EventRow(event: event, drinkCount: appState.totalDrinks(for: event.id))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                    .contextMenu {
                        Button(role: .destructive) {
                            deletingEventId = event.id
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
        } else if appState.activeEvent == nil {
            EmptyNightsState()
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
                Text("Tap \"Start New Night\" to begin\ntracking your first evening.")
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

// MARK: - Feature card

private struct FeatureCard<Content: View>: View {
    let title: String
    let icon: String
    let accent: Color
    let locked: Bool
    let destination: Route
    @ViewBuilder let previewContent: () -> Content
    @State private var showPaywall = false

    var body: some View {
        Group {
            if locked {
                Button { showPaywall = true } label: { card }
            } else {
                NavigationLink(value: destination) { card }
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showPaywall) {
            ProView(presentation: .modal)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(locked ? AppColors.textTertiary : accent)
                Spacer()
                if locked {
                    Text("PRO")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(AppColors.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(AppColors.accentDim)
                        .cornerRadius(6)
                }
            }

            Spacer(minLength: 10)

            previewContent()
                .opacity(locked ? 0.45 : 1.0)

            Spacer(minLength: 10)

            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(locked ? AppColors.textTertiary : AppColors.textSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 140)
        .premiumCard(
            radius: 18,
            tint: locked ? .clear : accent,
            tintOpacity: locked ? 0 : 0.06,
            borderTop: locked ? AppColors.rimLight : accent.opacity(0.45),
            borderBottom: AppColors.border
        )
    }
}

// MARK: - Section header

private struct FeatureSectionHeader: View {
    let label: String
    let accentColor: Color

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 13, weight: .bold))
                .tracking(1.8)
                .foregroundStyle(accentColor.opacity(0.85))
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [accentColor.opacity(0.35), Color.clear],
                        startPoint: .leading, endPoint: .trailing
                    )
                )
                .frame(height: 1)
        }
    }
}

// MARK: - Wide feature card (Drinks)

private struct FeatureCardWide: View {
    let title: String
    let subtitle: String
    let icon: String
    let accent: Color
    let locked: Bool
    let destination: Route
    let count: Int
    let countLabel: String

    @State private var showPaywall = false

    var body: some View {
        Group {
            if locked {
                Button { showPaywall = true } label: { card }
            } else {
                NavigationLink(value: destination) { card }
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showPaywall) {
            ProView(presentation: .modal)
        }
    }

    private var card: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(accent.opacity(locked ? 0.08 : 0.14))
                    .frame(width: 42, height: 42)
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(locked ? AppColors.textTertiary : accent)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(locked ? AppColors.textTertiary : AppColors.text)
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(AppColors.textTertiary)
            }

            Spacer()

            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text("\(count)")
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                    .foregroundStyle(locked ? AppColors.textTertiary : accent)
                Text(countLabel)
                    .font(.system(size: 13))
                    .foregroundStyle(AppColors.textTertiary)
            }

            if locked {
                Text("PRO")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppColors.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(AppColors.accentDim)
                    .cornerRadius(6)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .light))
                .foregroundStyle(AppColors.textTertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .premiumCard(
            radius: 16,
            tint: locked ? .clear : accent,
            tintOpacity: locked ? 0 : 0.04,
            borderTop: locked ? AppColors.rimLight : accent.opacity(0.3),
            borderBottom: AppColors.border
        )
    }
}

// MARK: - Feature card previews

private struct CalendarDotsPreview: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { offset in
                    let date = Calendar.current.date(byAdding: .day, value: -(6 - offset), to: Date()) ?? Date()
                    let hasEvent = appState.visibleEvents.contains {
                        Calendar.current.isDate($0.startTime, inSameDayAs: date)
                    }
                    RoundedRectangle(cornerRadius: 3)
                        .fill(hasEvent ? Color(hex: "#6B99FF") : AppColors.border)
                        .frame(width: 13, height: 26)
                }
            }
            Text("last 7 days")
                .font(.system(size: 13))
                .foregroundStyle(AppColors.textTertiary)
        }
    }
}

private struct StatsCardPreview: View {
    @EnvironmentObject var appState: AppState

    private var lastNightDrinks: Int? {
        guard let last = appState.visibleEvents.first else { return nil }
        return appState.totalDrinks(for: last.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(lastNightDrinks.map { "\($0)" } ?? "—")
                .font(.system(size: 26, weight: .bold, design: .monospaced))
                .foregroundStyle(AppColors.text)
            Text(lastNightDrinks != nil ? "last night" : "no data yet")
                .font(.system(size: 13))
                .foregroundStyle(AppColors.textTertiary)
        }
    }
}

private struct ChallengesCardPreview: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(appState.challenges.count)")
                .font(.system(size: 26, weight: .bold, design: .monospaced))
                .foregroundStyle(AppColors.text)
            Text("active")
                .font(.system(size: 13))
                .foregroundStyle(AppColors.textTertiary)
        }
    }
}

private struct DrinksCardPreview: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(appState.allDrinkTypes.count)")
                .font(.system(size: 26, weight: .bold, design: .monospaced))
                .foregroundStyle(AppColors.text)
            Text("drink types")
                .font(.system(size: 13))
                .foregroundStyle(AppColors.textTertiary)
        }
    }
}

private struct CoachCardPreview: View {
    @EnvironmentObject var appState: AppState

    private let sections: [(Color, String)] = [
        (Color(hex: "#5BC8FF"), "Medical"),
        (Color(hex: "#4CD964"), "Nutrition"),
        (Color(hex: "#BF5AF2"), "Behavioral"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(sections, id: \.1) { color, label in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(color)
                        .frame(width: 3, height: 14)
                    Text(label)
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.textTertiary)
                }
            }
            if let report = appState.latestWeeklyReport ?? appState.latestMonthlyReport {
                Text(report.type == .weekly ? "Weekly ready" : "Monthly ready")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(hex: "#BF5AF2"))
                    .padding(.top, 2)
            }
        }
    }
}

// MARK: - Event row

private struct EventRow: View {
    let event: NightEvent
    let drinkCount: Int

    private var dayNumber: String {
        DateFormatter().then { $0.dateFormat = "d" }.string(from: event.startTime)
    }

    private var monthAbbr: String {
        AppDates.formatter("MMM").string(from: event.startTime).uppercased()
    }

    private var timeString: String {
        DateFormatter().then { $0.dateFormat = "h:mm a" }.string(from: event.startTime)
    }

    private var isToday: Bool    { Calendar.current.isDateInToday(event.startTime) }
    private var isYesterday: Bool { Calendar.current.isDateInYesterday(event.startTime) }

    var body: some View {
        HStack(spacing: 14) {
            // Date column — serif, no separator line
            VStack(spacing: 0) {
                if isToday {
                    Text("NOW")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.5)
                        .foregroundStyle(AppColors.accent)
                    Text(dayNumber)
                        .font(.system(size: 28, weight: .bold, design: .serif))
                        .foregroundStyle(AppColors.accent)
                } else if isYesterday {
                    Text("YEST")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.5)
                        .foregroundStyle(AppColors.textTertiary)
                    Text(dayNumber)
                        .font(.system(size: 28, weight: .bold, design: .serif))
                        .foregroundStyle(AppColors.text)
                } else {
                    Text(dayNumber)
                        .font(.system(size: 28, weight: .bold, design: .serif))
                        .foregroundStyle(AppColors.text)
                    Text(monthAbbr)
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1)
                        .foregroundStyle(AppColors.textTertiary)
                }
            }
            .frame(width: 38)

            // Event info
            VStack(alignment: .leading, spacing: 3) {
                Text(event.displayName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                    .lineLimit(1)
                Text(timeString)
                    .font(.system(size: 14))
                    .foregroundStyle(AppColors.textTertiary)
            }

            Spacer()

            // Drink count pill + chevron
            HStack(spacing: 8) {
                Text("\(drinkCount)")
                    .font(.system(size: 15, weight: .bold, design: .serif))
                    .foregroundStyle(AppColors.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(AppColors.accentDim)
                    .cornerRadius(20)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColors.textTertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .premiumCard(radius: 16)
    }
}

// MARK: - DateFormatter convenience

private extension DateFormatter {
    func then(_ configure: (DateFormatter) -> Void) -> DateFormatter {
        configure(self)
        return self
    }
}
