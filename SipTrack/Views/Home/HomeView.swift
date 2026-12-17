import SwiftUI

/// Nights, the root of its tab. It reads the app's state, keeps the navigation, the update
/// check and the photo timers, and hands plain values to `NightsContent`, which draws them.
struct HomeView: View {
    @EnvironmentObject var appState: AppState
    @Environment(Router.self) private var router
    @EnvironmentObject var firebase: FirebaseManager
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("appStoreUpdate.dismissedVersion") private var dismissedUpdateVersion = ""
    @State private var availableUpdate: AppStoreUpdate?
    @State private var nextUpdateCheck = Date.distantPast
    @State private var deletingEventId: String? = nil
    /// Nights tapped again in the tab bar at this root: back to the top.
    @State private var scrollPosition = ScrollPosition(edge: .top)
    /// What the night cards show (`NightCardMode`).
    @AppStorage("home.nightCards") private var cardModeRaw = NightCardMode.photos.rawValue

    var body: some View {
        // The night tiles stop their photo reels while Nights is behind another tab. They are
        // built lazily, outside `body`, and the Router redraws a view only for what its
        // `body` read.
        let _ = router.selectedTab
        ZStack(alignment: .bottom) {
            DSColor.background.ignoresSafeArea()

            ScrollView {
                NightsContent(
                    isSignedIn: firebase.isSignedIn,
                    nights: firebase.isSignedIn ? pastNights : [],
                    hasActiveNight: appState.activeEvent != nil,
                    cardMode: cardMode,
                    coachHasNews: appState.latestWeeklyReport != nil || appState.latestMonthlyReport != nil,
                    header: { HomeHeader(date: today) },
                    notices: { notices },
                    hero: { PeriodRing() },
                    card: { event, size in
                        NightTile(event: event, mode: cardMode.wrappedValue, size: size,
                                  isOnScreen: router.selectedTab == .home)
                            .contextMenu {
                                Button(role: .destructive) {
                                    deletingEventId = event.id
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                )
            }
            .scrollPosition($scrollPosition)

            if appState.syncFailed {
                NightsSyncBanner(onRetry: { appState.retrySync() })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // No navigation bar on this root: the date header is its title, and the tab bar
        // switches tabs.
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: router.nightsReselect) { _, _ in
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

    /// What sits between the greeting and the ring, each a block of the column. The running
    /// night first, above the morning check-in and everything else: its BAC at a glance, one
    /// tap to the night. Starting a night and its camera are the tab bar's centre button.
    @ViewBuilder
    private var notices: some View {
        if firebase.isSignedIn, let active = appState.activeEvent {
            NavigationLink(value: Route.event(active.id)) {
                ActiveNight(event: active)
            }
            .buttonStyle(DSPlainButtonStyle())
        }
        if let update = availableUpdate, update.version != dismissedUpdateVersion {
            NightsUpdateBanner(version: update.version, storeURL: AppStoreUpdate.productURL) {
                dismissedUpdateVersion = update.version
            }
        }
        if firebase.isSignedIn {
            // The morning after: from the night's morning time until the next
            // night starts, for the latest night with no plan yet.
            if let checkInId = appState.morningCheckInEventId() {
                MorningCheckInCard(eventId: checkInId)
            }
            if let userID = appState.currentUserId {
                GettingStartedCard(userID: userID)
                    .id(userID)
            }
        }
    }

    /// Worked out here, so it follows every redraw of the screen, not only the profile's.
    private var today: String {
        AppDates.formatter("EEEE, MMM d").string(from: Date())
    }

    /// The running night has its own card above.
    private var pastNights: [NightEvent] {
        appState.visibleEvents.filter { $0.id != appState.activeEvent?.id }
    }

    private var cardMode: Binding<NightCardMode> {
        Binding(get: { NightCardMode(rawValue: cardModeRaw) ?? .photos },
                set: { next in
                    guard next.rawValue != cardModeRaw else { return }
                    Haptics.shared.play(.selection)
                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) {
                        cardModeRaw = next.rawValue
                    }
                })
    }
}

// MARK: - Header

/// A view of its own, so a friends or feed change redraws only this, not all of HomeView.
private struct HomeHeader: View {
    @EnvironmentObject var friends: FriendsStore
    let date: String

    var body: some View {
        NightsHeader(
            date: date,
            greeting: NightsHeader.greeting(name: friends.myProfile?.name,
                                            username: friends.myProfile?.username)
        )
    }
}

// MARK: - Running night

private struct ActiveNight: View {
    @EnvironmentObject var appState: AppState
    let event: NightEvent

    var body: some View {
        // Read so the level and the time redraw on every tick.
        let _ = appState.bacTick
        let bac = appState.currentBAC(for: event.id)
        let stage = IntoxicationStage.stage(for: bac)
        let minutes = Int(max(0, -event.startTime.timeIntervalSinceNow) / 60)
        NightsActiveNightCard(night: NightsActiveNight(
            name: event.displayName,
            bac: bac,
            stageName: stage.name,
            stageColor: stage.color,
            drinks: appState.totalDrinks(for: event.id),
            elapsed: NightsActiveNight.elapsedText(minutes: minutes)
        ))
    }
}

// MARK: - Period ring

/// The chosen number over the chosen period, read from the app's state for
/// `NightsPeriodHero`. It keeps the choices and the custom range, and presents the range's
/// sheet.
private struct PeriodRing: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("home.ringPeriod") private var stored = RingPeriod.week.rawValue
    @AppStorage("home.ringMetric") private var storedMetric = RingMetric.drinks.rawValue
    @AppStorage("home.ringCustomFrom") private var customFrom = Date().addingTimeInterval(-89 * 86_400).timeIntervalSince1970
    @AppStorage("home.ringCustomTo") private var customTo = Date().timeIntervalSince1970
    @State private var picking = false

    private struct Totals {
        let value: Double
        let nights: Int
        let days: Int
        let share: Double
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
                      share: Double(out) / Double(max(1, length)))
    }

    private var spring: Animation? {
        reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8)
    }

    private var rangeText: String {
        let formatter = AppDates.formatter("d MMM")
        return "\(formatter.string(from: range.from)) – \(formatter.string(from: range.to))"
    }

    var body: some View {
        let current = totals
        NightsPeriodHero(
            values: NightsRingValues(
                period: period, metric: metric, value: current.value, nights: current.nights,
                days: current.days, share: current.share, rangeText: period == .custom ? rangeText : "",
                metricChoices: RingMetric.choices(showsCalories: appState.showsCalories)
            ),
            onChoosePeriod: { option in
                choose(option)
                if option == .custom { picking = true }
            },
            onSwipeToPeriod: { choose($0) },
            onChooseMetric: { chooseMetric($0) },
            onPickRange: { picking = true }
        )
        .sheet(isPresented: $picking) {
            RangePicker(from: $customFrom, to: $customTo)
        }
    }

    private func chooseMetric(_ next: RingMetric) {
        guard next != metric else { return }
        Haptics.shared.play(.selection)
        withAnimation(spring) { storedMetric = next.rawValue }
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

/// One past night in the carousel, read from the app's state for `NightCard`. Photos: the
/// night's photos, one every 3 seconds, and a tap plays the slideshow; a night with none
/// shows its drinks and opens the night. Stats: a short summary, and a tap opens the night.
private struct NightTile: View {
    @EnvironmentObject var appState: AppState
    let event: NightEvent
    let mode: NightCardMode
    let size: CGSize
    /// False while another tab covers Nights, so the photos hold still.
    let isOnScreen: Bool

    /// Taken on this phone with the app's camera; nights from elsewhere have none here.
    @State private var photos: [StoryAsset] = []
    /// The photo on show.
    @State private var photoIndex = 0

    private var showsPhotos: Bool { mode == .photos && !photos.isEmpty }

    var body: some View {
        NavigationLink(value: showsPhotos ? Route.stories(event.id) : Route.summary(event.id)) {
            NightCard(date: AppDates.formatter("EEE d MMM").string(from: event.startTime),
                      name: event.displayName, face: face, size: size) {
                if showsPhotos {
                    NightPhotoReel(photos: photos, size: size, isPlaying: isOnScreen, index: $photoIndex)
                }
            }
        }
        .buttonStyle(DSPlainButtonStyle())
        .task(id: appState.nightPhotoRevision) {
            photos = NightPhotoStore.assets(eventId: event.id)
        }
    }

    private var face: NightCardFace {
        if showsPhotos { return .photos(count: photos.count, showing: photoIndex) }
        if mode == .stats { return .stats(stats) }
        return .drinks(appState.totalDrinks(for: event.id))
    }

    private var stats: [NightCardStat] {
        let drinks = appState.totalDrinks(for: event.id)
        let peak = appState.peakBAC(for: event)
        let minutes = max(0, Int(event.duration / 60))
        var lines = [
            NightCardStat(value: "\(drinks)", label: drinks == 1 ? "drink" : "drinks"),
            NightCardStat(value: peak > 0 ? String(format: "%.3f", peak) : "–", label: "peak BAC"),
        ]
        if appState.showsCalories {
            let calories = Int(appState.totalCalories(for: event.id).rounded())
            lines.append(NightCardStat(value: calories.formatted(), label: "cal"))
        }
        lines.append(NightCardStat(value: minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m",
                                   label: "out"))
        return lines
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
