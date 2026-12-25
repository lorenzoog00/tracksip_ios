import SwiftUI

/// The night under way: the glass, the three drinks under the thumb, what to add, and
/// tonight's log. Once the night is over it is the night's summary, right here.
struct NightScreen: View {
    let eventId: String
    var guideTarget: EventGuideTarget?

    @Environment(NightStore.self) private var nights
    @Environment(LiveNightController.self) private var liveNight
    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(ProfileStore.self) private var profile
    @Environment(NightActions.self) private var actions
    @Environment(Router.self) private var router
    @Environment(\.playHaptic) private var playHaptic
    @Environment(\.hapticEngine) private var hapticEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showsFood = false
    @State private var showsWater = false
    @State private var editedDrink: DrinkEntry?
    @State private var pendingDrink: PendingDrinkWarning?
    @State private var showsProgress = false
    @State private var showsDrawer = false
    /// "Heads up" for a drink picked in the drawer: a sheet too, so it waits for that to close.
    @State private var drawerWarning: PendingDrinkWarning?
    @State private var showsDrinksScreen = false
    @State private var screenHeight: CGFloat = 700
    private static let drinkPickerAnchor = "drink-picker"
    /// The night into its summary, timed with "Night over" as it covers the screen (`NightOverHost`).
    private static let summaryFade: Animation = .easeInOut(duration: 0.35)

    private var event: NightEvent? { nights.events.first { $0.id == eventId } }

    var body: some View {
        // The glass and the drink timer stop while Nights is behind another tab. They read the
        // tab inside the scroll reader's closure, which runs outside `body`, and the Router
        // redraws a view only for what its `body` read.
        let _ = router.selectedTab
        Group {
            if let event {
                if event.isActive {
                    ScrollViewReader { scroll in
                        content(event: event, scroll: scroll)
                    }
                    .transition(.opacity)
                } else {
                    // Ended while open (End, the Watch, a quiet night ended on its own, another
                    // phone) or opened from a lock screen that outlived the night: its summary,
                    // right here, so a night that is over never shows as still running.
                    SummaryScreen(eventId: eventId)
                        .transition(.opacity)
                }
            } else {
                Text("Event not found")
                    .dsText(.body, color: DSColor.textSecondary)
            }
        }
        // Once "Night over" covers it: changing sooner shows through as it fades in.
        .animation(Self.summaryFade.delay(actions.isNightEnding() ? 0.4 : 0), value: event?.isActive)
    }

    private func content(event: NightEvent, scroll: ScrollViewProxy) -> some View {
        let bacLimit = BACCalculator.drivingThreshold(limit: event.bacLimit ?? profile.userProfile.resolvedBACLimit)

        return nightList(event: event, bacLimit: bacLimit)
            .task(id: guideTarget) {
                guard guideTarget == .drinks else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                scroll.scrollTo(Self.drinkPickerAnchor, anchor: .center)
            }
            .overlay(alignment: .top) { addedToast }
            .background(DSColor.background.ignoresSafeArea())
            .navigationTitle(event.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("\(event.displayName) · \(NightFormat.duration(liveNight.bacTick.timeIntervalSince(event.startTime)))")
                        .dsText(.headline, color: DSColor.textSecondary)
                        .lineLimit(1)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showsProgress = true } label: {
                        Label("Stats", systemImage: "chart.bar.fill")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.dsPill)
                }
            }
            .onAppear { hapticEngine.prepare() }
            .navigationDestination(isPresented: $showsDrinksScreen) { DrinksScreen().endsAboveAppTabBar() }
            .sheet(isPresented: $showsDrawer, onDismiss: {
                warn(drawerWarning)
                drawerWarning = nil
            }) {
                DrinkPickerScreen(
                    eventId: event.id,
                    onPick: { drink, size in
                        // One drink a visit: not a second tap as the drawer falls.
                        guard showsDrawer else { return }
                        drawerWarning = logOrWarning(drink, size: size, event: event)
                        showsDrawer = false
                    },
                    onManage: {
                        showsDrinksScreen = true
                        showsDrawer = false
                    }
                )
            }
            .sheet(item: $editedDrink) { entry in
                EditEntryScreen(entry: entry, onSave: actions.updateDrink, onDelete: { remove(.drink(entry)) })
            }
            .sheet(isPresented: $showsWater) {
                WaterSheet(usual: nights.usualWaterMl, onAdd: { volumeMl in
                    actions.addWater(eventId, volumeMl)
                    showsWater = false
                }, onCancel: { showsWater = false })
            }
            .sheet(isPresented: $showsFood) {
                FoodSheet(onPick: { type in
                    actions.addFood(eventId, type)
                    playHaptic(.light)
                    showsFood = false
                }, onCancel: { showsFood = false })
            }
            // The "Heads up" and "Water break" notices after a drink are shown by RootView,
            // so they appear wherever the drink was added, not only on this screen.
            .sheet(item: $pendingDrink) { warning in
                OverLimitWarningSheet(
                    warning: warning,
                    onDrinkAnyway: {
                        logDrink(warning.drinkType, size: warning.size)
                        pendingDrink = nil
                    },
                    onAddWater: {
                        actions.addWater(eventId, nil)
                        pendingDrink = nil
                    },
                    onAddSnack: {
                        pendingDrink = nil
                        showsFood = true
                    },
                    onWait: { pendingDrink = nil },
                    onCancel: { pendingDrink = nil }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showsProgress) {
                NightProgressScreen(eventId: eventId)
            }
    }

    /// The glass, the three buttons and tonight's log. A list, so the log can be swiped.
    private func nightList(event: NightEvent, bacLimit: Double) -> some View {
        _ = liveNight.bacTick
        let bac = nights.currentBAC(for: eventId)
        let drinks = nights.drinks(on: eventId).sorted { $0.timestamp > $1.timestamp }
        let water = nights.water(on: eventId)
        let items = (drinks.map(NightLogItem.drink) + water.map(NightLogItem.water)
            + nights.food(on: eventId).map(NightLogItem.food)).sorted { $0.timestamp > $1.timestamp }
        let counts = drinks.reduce(into: [String: Int]()) { $0[$1.drinkTypeId, default: 0] += $1.quantity }
        let drinkCount = NightStats.totalDrinks(drinks)
        let isOnScreen = router.selectedTab == .home
        let isOverLimit = event.drivingMode && bac >= bacLimit
        let reachedCeiling = event.targetBAC.flatMap { bac >= $0 ? $0 : nil }

        return List {
            if isOverLimit {
                DriveWarningBanner(bac: bac, hoursToDrive: nights.hoursToDrive(for: eventId, limit: bacLimit))
                    .nightRow()
            }

            NightGlass(
                bac: bac,
                hoursToSober: nights.hoursToSober(for: eventId),
                limit: event.drivingMode ? bacLimit : nil,
                pours: drinkCount,
                height: min(250, max(190, screenHeight * 0.32)),
                isOnScreen: isOnScreen
            )
            .nightRow()

            if let reachedCeiling {
                TargetBACBanner(bac: bac, target: reachedCeiling)
                    .nightRow()
            }

            VStack(spacing: DSSpacing.xs) {
                NightDial(
                    drinks: liveNight.quickPicks(for: eventId, among: catalog.allDrinkTypes),
                    counts: counts,
                    onPick: { drink, size in warn(logOrWarning(drink, size: size, event: event)) }
                )
                // The hint until there is a drink to time, and whenever the guide points here.
                if let latest = latestDrink(drinks.first), guideTarget != .drinks {
                    DrinkTimeBar(title: latest.title, time: latest.time, isOnScreen: isOnScreen)
                        .padding(.top, DSSpacing.xxs)
                } else {
                    Text("Tap to log. Hold for sizes.")
                        .dsText(.footnote, color: guideTarget == .drinks ? DSColor.accent : DSColor.textTertiary)
                }
            }
            .padding(.vertical, DSSpacing.xs)
            .guideHighlight(guideTarget == .drinks)
            .nightRow()
            .id(Self.drinkPickerAnchor)

            NightActionRow(
                onAllDrinks: { showsDrawer = true },
                onWater: { showsWater = true },
                onFood: { showsFood = true },
                onEnd: askToEnd,
                guideTarget: guideTarget
            )
            .nightRow()

            logHeader(drinkCount: drinkCount, waterCount: water.count, isEmpty: items.isEmpty)
                .nightRow()

            ForEach(items) { item in
                logRow(item, latestDrinkId: drinks.first?.id)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .animation(DSMotion.settle, value: items.map(\.id))
        // What the clock brings or takes away: the banners, the time to sober, a level's words.
        .animation(reduceMotion ? nil : DSMotion.settle, value: [isOverLimit, reachedCeiling != nil, bac > 0])
        .animation(reduceMotion ? nil : DSMotion.settle, value: IntoxicationStage.stage(for: bac).name)
        // With the room under the tab bar, so the glass is one size whether it shows or not.
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height + $0.safeAreaInsets.bottom }) { screenHeight = $0 }
    }

    /// The drink under way, for the bar under the buttons; nil hours after the last one.
    private func latestDrink(_ entry: DrinkEntry?) -> (title: String, time: DrinkTime)? {
        guard let entry, Date().timeIntervalSince(entry.timestamp) < 6 * 60 * 60,
              let type = catalog.allDrinkTypes.first(where: { $0.id == entry.drinkTypeId }) else { return nil }
        let minutes = type.drinkingMinutes(volumeMl: entry.volumeOverrideMl, quantity: entry.quantity)
        return (DrinkTime.title(name: type.name, isPreset: type.isPreset),
                DrinkTime(startedAt: entry.timestamp, minutes: max(1, minutes)))
    }

    private func logHeader(drinkCount: Int, waterCount: Int, isEmpty: Bool) -> some View {
        let balance = waterCount - drinkCount
        let balanceText = balance > 0 ? "+\(balance)" : "\(balance)"
        let balanceColor = balance < 0 ? DSColor.danger : (balance > 0 ? DSColor.success : DSColor.textSecondary)
        let calories = profile.showsCalories ? " · \(Int(nights.totalCalories(for: eventId))) cal" : ""

        return VStack(alignment: .leading, spacing: DSSpacing.xxs / 2) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    title
                    Spacer(minLength: DSSpacing.xs)
                    tally(drinkCount, calories: calories, balance: balanceText, color: balanceColor)
                }
                VStack(alignment: .leading, spacing: 0) {
                    title
                    tally(drinkCount, calories: calories, balance: balanceText, color: balanceColor)
                }
            }
            Text(isEmpty ? "Nothing yet. Tap a drink above." : "Swipe left to delete. Tap a drink to edit it.")
                .dsText(.footnote, color: DSColor.textTertiary)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.top, DSSpacing.xs)
    }

    private var title: some View {
        Text("Tonight").dsText(.title, color: DSColor.textPrimary)
    }

    /// "4 drinks · 860 cal · water -3", which explains the water number.
    private func tally(_ drinkCount: Int, calories: String, balance: String, color: Color) -> some View {
        Button(action: explainHydration) {
            HStack(spacing: DSSpacing.xxs) {
                Text("\(drinkCount) \(drinkCount == 1 ? String(localized: "drink") : String(localized: "drinks"))\(calories) ·")
                Text("water \(balance)").foregroundStyle(color)
                Image(systemName: "info.circle")
            }
            .contentTransition(.numericText())
            .dsText(.footnote, weight: .medium, color: DSColor.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(minHeight: DSSize.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityHint("Explains the water number")
    }

    private func explainHydration() {
        actions.showNotice(Notice(
            icon: "drop.fill",
            tone: .water,
            title: String(localized: "Hydration goal"),
            message: String(localized: "Aim for one glass of water per drink you log. The number is glasses of water logged minus drinks logged."),
            actions: [NoticeAction(String(localized: "Got it"))]
        ))
    }

    private func askToEnd() {
        actions.showNotice(Notice(
            icon: "moon.zzz.fill",
            tone: .danger,
            title: String(localized: "End this night?"),
            message: String(localized: "Your drinks stop being tracked and the summary is written. You can't reopen it."),
            actions: [
                // This screen turns into the summary as the night ends (`body`), under
                // "Night over" (`NightOverHost`).
                NoticeAction(String(localized: "End the night"), kind: .destructive) { [actions, eventId] in actions.endNight(eventId) },
                NoticeAction(String(localized: "Keep going"), kind: .quiet)
            ]
        ))
    }

    private func logRow(_ item: NightLogItem, latestDrinkId: String?) -> some View {
        Group {
            if case .drink(let entry) = item {
                Button { editedDrink = entry } label: {
                    NightLogRow(item: item, drinkType: catalog.allDrinkTypes.first { $0.id == entry.drinkTypeId },
                                isLatestDrink: entry.id == latestDrinkId)
                }
                .buttonStyle(DSPlainButtonStyle())
                .accessibilityHint("Edits this drink")
            } else {
                NightLogRow(item: item, drinkType: nil, isLatestDrink: false)
            }
        }
        .padding(.horizontal, DSSpacing.m)
        .nightRow(vertical: DSSpacing.xxs)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { remove(item) } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func remove(_ item: NightLogItem) {
        actions.remove(item, drinkTypes: catalog.allDrinkTypes, playHaptic: playHaptic)
    }

    private var addedToast: some View {
        let log = nights.newestUndo(on: eventId)
        return ZStack {
            if let log {
                toast(for: log)
                    // A new id per log: the newest comes in as the one it replaces goes.
                    .id(log.id)
                    // In its place, not from the edge: the bar's buttons are up there.
                    .transition(reduceMotion ? .opacity : AnyTransition.offset(y: -DSSpacing.s).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? DSMotion.fade : DSMotion.settle, value: log?.id)
    }

    @ViewBuilder
    private func toast(for log: NightLogItem) -> some View {
        switch log {
        case .drink(let entry):
            let type = catalog.allDrinkTypes.first { $0.id == entry.drinkTypeId }
            NightAddedToast(symbol: type?.sfSymbol ?? "cup.and.saucer.fill", tint: DSColor.accent,
                            title: log.name(among: catalog.allDrinkTypes), message: String(localized: "added to your night"),
                            onUndo: actions.undoDrink)
        case .water(let entry):
            NightAddedToast(symbol: "drop.fill", tint: DSColor.water,
                            title: String(localized: "Water · \(WaterAmount.text(entry.volumeMl))"), message: String(localized: "stay hydrated 💧"),
                            onUndo: actions.undoWater)
        case .food:
            EmptyView()
        }
    }

    // MARK: - Logging a drink

    /// Logs the drink, unless it would take the night past its ceiling or its driving limit:
    /// then hands back the "Heads up" that asks first, with water, a snack or a wait instead.
    private func logOrWarning(_ drink: DrinkType, size: ServingSizeOption?, event: NightEvent) -> PendingDrinkWarning? {
        guard nights.activeEvent?.id == event.id else { return nil }
        let size = size.flatMap { $0.volumeMl == drink.defaultVolumeMl ? nil : $0 }
        let warning = nights.drinkWarning(for: drink, size: size, event: event)
        if warning == nil { logDrink(drink, size: size) }
        return warning
    }

    private func warn(_ warning: PendingDrinkWarning?) {
        guard let warning else { return }
        pendingDrink = warning
        playHaptic(.warning)
    }

    private func logDrink(_ drink: DrinkType, size: ServingSizeOption?) {
        guard nights.activeEvent?.id == eventId else { return }
        actions.addDrink(eventId, drink, size)
    }
}

private extension View {
    /// A bare list row: no separator or background, and this screen's own spacing.
    func nightRow(vertical: CGFloat = DSSpacing.xs) -> some View {
        listRowInsets(EdgeInsets(top: vertical, leading: 0, bottom: vertical, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}
