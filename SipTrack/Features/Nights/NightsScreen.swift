import SwiftUI

/// Nights, the root of its tab. It reads the nights and the account from their stores, keeps
/// the navigation, the update check and what the cards show, and hands plain values to
/// `NightsContent`, which draws them.
struct NightsScreen: View {
    @Environment(NightStore.self) private var nights
    @Environment(NightActions.self) private var nightActions
    @Environment(SessionStore.self) private var session
    @Environment(CoachStore.self) private var coach
    @Environment(ReportsStore.self) private var reports
    @Environment(SettingsEnvironment.self) private var settings
    @Environment(Router.self) private var router
    @EnvironmentObject private var firebase: FirebaseManager
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic
    @AppStorage("appStoreUpdate.dismissedVersion") private var dismissedUpdateVersion = ""
    @State private var availableUpdate: AppStoreUpdate?
    @State private var nextUpdateCheck = Date.distantPast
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
                    hasActiveNight: nights.activeEvent != nil,
                    cardMode: cardMode,
                    coachHasNews: coach.latestWeeklyReport != nil || coach.latestMonthlyReport != nil,
                    header: { NightsGreeting(date: today) },
                    notices: { notices },
                    hero: { NightsPeriodRing() },
                    card: { event, size in
                        NightTile(event: event, mode: cardMode.wrappedValue, size: size,
                                  isOnScreen: router.selectedTab == .home)
                            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
                            .contextMenu {
                                Button(role: .destructive) {
                                    confirmDelete(event.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                )
            }
            .scrollPosition($scrollPosition)

            // In a stack of its own, so the animation moves the bar and nothing else.
            ZStack {
                if session.syncFailed {
                    NightsSyncBanner(onRetry: nightActions.retrySync)
                        .transition(DSMotion.slide(from: .bottom, reduceMotion: reduceMotion))
                }
            }
            .animation(DSMotion.settle, value: session.syncFailed)
        }
        // No navigation bar on this root: the date header is its title, and the tab bar
        // switches tabs.
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: router.nightsReselect) { _, _ in
            withAnimation(reduceMotion ? nil : DSMotion.scroll) { scrollPosition.scrollTo(edge: .top) }
        }
        .task(id: scenePhase) { await checkForUpdate() }
    }

    /// What sits between the greeting and the ring, each a block of the column. The running
    /// night first, above the morning check-in and everything else: its BAC at a glance, one
    /// tap to the night. Starting a night and its camera are the tab bar's centre button.
    @ViewBuilder
    private var notices: some View {
        if firebase.isSignedIn, let active = nights.activeEvent {
            NavigationLink(value: Route.event(active.id)) {
                NightsRunningNight(event: active)
            }
            .buttonStyle(DSPlainButtonStyle())
        }
        if let update = availableUpdate, update.version != dismissedUpdateVersion {
            NightsUpdateBanner(version: update.version, storeURL: AppStoreUpdate.productURL) {
                withAnimation(reduceMotion ? nil : DSMotion.travel) { dismissedUpdateVersion = update.version }
            }
        }
        if firebase.isSignedIn {
            // The morning after: from the night's morning time until the next
            // night starts, for the latest night with no plan yet.
            if let checkInId = reports.morningCheckInEventId() {
                MorningCheckInCard(eventId: checkInId)
            }
            if let userID = session.currentUserId {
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
        nights.visibleEvents.filter { $0.id != nights.activeEvent?.id }
    }

    private var cardMode: Binding<NightCardMode> {
        Binding(get: { NightCardMode(rawValue: cardModeRaw) ?? .photos },
                set: { next in
                    guard next.rawValue != cardModeRaw else { return }
                    playHaptic(.selection)
                    withAnimation(reduceMotion ? nil : DSMotion.settle) {
                        cardModeRaw = next.rawValue
                    }
                })
    }

    /// At most once an hour while the app is in front, five minutes after a failure.
    private func checkForUpdate() async {
        guard scenePhase == .active, Date.now >= nextUpdateCheck else { return }
        do {
            let update = try await AppStoreUpdate.check()
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : DSMotion.travel) { availableUpdate = update }
            nextUpdateCheck = Date.now.addingTimeInterval(60 * 60)
        } catch {
            guard !Task.isCancelled else { return }
            nextUpdateCheck = Date.now.addingTimeInterval(5 * 60)
        }
    }

    private func confirmDelete(_ id: String) {
        settings.showNotice(.deleteNight {
            withAnimation(reduceMotion ? nil : DSMotion.settle) { nightActions.delete(id) }
        })
    }
}

extension Notice {
    /// Asks before a night goes, from its card or its Summary.
    static func deleteNight(_ delete: @escaping () -> Void) -> Notice {
        Notice(
            icon: "trash.fill", tone: .danger, title: String(localized: "Delete this night?"),
            message: String(localized: "Every drink, water and snack logged that night goes with it. This can't be undone."),
            actions: [NoticeAction(String(localized: "Delete"), kind: .destructive, handler: delete),
                      NoticeAction(String(localized: "Cancel"), kind: .quiet)]
        )
    }
}

// MARK: - Header

/// A view of its own, so a friends or feed change redraws only this, not the whole screen.
private struct NightsGreeting: View {
    @EnvironmentObject private var friends: FriendsStore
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

private struct NightsRunningNight: View {
    @Environment(NightStore.self) private var nights
    @Environment(LiveNightController.self) private var liveNight
    let event: NightEvent

    var body: some View {
        // Read so the level and the time redraw on every tick.
        let _ = liveNight.bacTick
        let bac = nights.currentBAC(for: event.id)
        let stage = IntoxicationStage.stage(for: bac)
        NightsActiveNightCard(night: NightsActiveNight(
            name: event.displayName,
            bac: bac,
            stageName: stage.name,
            stageColor: stage.colorOnDark,
            drinks: nights.totalDrinks(for: event.id),
            elapsed: FriendNightFormat.duration(-event.startTime.timeIntervalSinceNow)
        ))
    }
}
