import SwiftUI

struct ActiveEventView: View {
    let eventId: String
    var guideTarget: EventGuideTarget? = nil
    @EnvironmentObject var appState: AppState
    @Environment(Router.self) private var router

    @State private var showEndConfirm     = false
    @State private var showFoodSheet      = false
    @State private var showEditEntry: DrinkEntry? = nil
    @State private var pendingDrink: PendingDrinkWarning? = nil
    @State private var showStats          = false
    @State private var showDrawer         = false
    /// Picked in the drawer, logged once it has closed: the limit warning is a sheet too.
    @State private var drawerPick: (drink: DrinkType, size: ServingSizeOption?)? = nil
    @State private var wantsDrinksScreen  = false
    @State private var showDrinksScreen   = false
    @State private var screenHeight: CGFloat = 700
    private static let drinkPickerAnchor = "drink-picker"

    private var event: NightEvent? { appState.events.first { $0.id == eventId } }
    private var eventEntries: [DrinkEntry] { appState.entries.filter { $0.eventId == eventId }.sorted { $0.timestamp > $1.timestamp } }
    var eventFood: [FoodEntry] { appState.foodEntries.filter { $0.eventId == eventId } }
    private var eventWater: [WaterEntry] { appState.waterEntries.filter { $0.eventId == eventId } }
    private var currentBAC: Double {
        _ = appState.bacTick
        return appState.currentBAC(for: eventId)
    }

    /// Everything logged tonight, newest first.
    private var logItems: [NightLogItem] {
        let drinks = eventEntries.map { NightLogItem.drink($0) }
        let water = eventWater.map { NightLogItem.water($0) }
        let food = eventFood.map { NightLogItem.food($0) }
        return (drinks + water + food).sorted { $0.timestamp > $1.timestamp }
    }

    /// The drink under way, for the bar under the buttons; nil hours after the last one.
    private var latestDrink: (title: String, time: DrinkTime)? {
        guard let entry = eventEntries.first, Date().timeIntervalSince(entry.timestamp) < 6 * 60 * 60,
              let type = appState.allDrinkTypes.first(where: { $0.id == entry.drinkTypeId }) else { return nil }
        let minutes = type.drinkingMinutes(volumeMl: entry.volumeOverrideMl, quantity: entry.quantity)
        return (DrinkTime.title(name: type.name, isPreset: type.isPreset),
                DrinkTime(startedAt: entry.timestamp, minutes: max(1, minutes)))
    }

    /// The lock screen's three drinks, in the same places (`AppState.quickPicks`).
    private var dialDrinks: [DrinkType] {
        appState.quickPicks(for: eventId, among: appState.allDrinkTypes)
    }

    var body: some View {
        // The glass and the drink timer stop while Nights is behind another tab. They read the
        // tab inside the scroll reader's closure, which runs outside `body`, and the Router
        // redraws a view only for what its `body` read.
        let _ = router.selectedTab
        Group {
            if let event = event {
                if event.isActive {
                    ScrollViewReader { scroll in
                        content(event: event, scroll: scroll)
                    }
                    .transition(.opacity)
                } else {
                    // Ended while open (End, the Watch, a quiet night ended on its own, another
                    // phone) or opened from a lock screen that outlived the night: its summary,
                    // right here, so a night that is over never shows as still running.
                    SummaryView(eventId: eventId)
                        .transition(.opacity)
                }
            } else {
                Text("Event not found")
                    .foregroundStyle(AppColors.textSecondary)
            }
        }
        // Once "Night over" covers it: changing sooner shows through as it fades in.
        .animation(.easeInOut(duration: 0.35).delay(appState.nightEnding == nil ? 0 : 0.4), value: event?.isActive)
    }

    private func content(event: NightEvent, scroll: ScrollViewProxy) -> some View {
        let bacLimit = BACCalculator.drivingThreshold(limit: event.bacLimit ?? appState.userProfile.resolvedBACLimit)

        return nightList(event: event, bacLimit: bacLimit)
        .task(id: guideTarget) {
            guard guideTarget == .drinks else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            scroll.scrollTo(Self.drinkPickerAnchor, anchor: .center)
        }
        // Top toast — slides in from above when a drink or water is added
        .overlay(alignment: .top) { addedToast }
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(event.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("\(event.displayName) · \(Self.elapsed(from: event.startTime, to: appState.bacTick))")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)
            }
            ToolbarItem(placement: .navigationBarTrailing) { statsButton }
        }
        .onAppear { Haptics.shared.prepare() }
        .navigationDestination(isPresented: $showDrinksScreen) { DrinksView().endsAboveAppTabBar() }
        .sheet(isPresented: $showDrawer, onDismiss: { afterDrawer(event: event, bacLimit: bacLimit) }) {
            NightDrinkDrawer(
                event: event,
                onPick: { drink, size in
                    drawerPick = (drink, size)
                    showDrawer = false
                },
                onManage: {
                    wantsDrinksScreen = true
                    showDrawer = false
                }
            )
            .environmentObject(appState)
        }
        .sheet(item: $showEditEntry) { entry in
            EditEntryView(entry: entry, onDelete: { remove(.drink(entry)) })
        }
        .sheet(isPresented: $showFoodSheet) {
            VStack(spacing: 20) {
                Text("What did you eat?")
                    .font(.headline)
                    .padding(.top, 24)

                HStack(spacing: 16) {
                    ForEach([StomachState.snack, .fullMeal], id: \.self) { type in
                        Button {
                            appState.addFoodEntry(eventId: eventId, type: type)
                            showFoodSheet = false
                        } label: {
                            VStack(spacing: 8) {
                                Text(type.emoji)
                                    .font(.system(size: 40))
                                Text(type.displayName)
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                            .background(Color(.systemGray6))
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)

                Button("Cancel") { showFoodSheet = false }
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 24)
            }
            .presentationDetents([.height(260)])
        }
        .onChange(of: showEndConfirm) { _, asked in
            guard asked else { return }
            showEndConfirm = false
            NoticeCenter.shared.show(Notice(
                icon: "moon.zzz.fill",
                tone: .danger,
                title: "End this night?",
                message: "Your drinks stop being tracked and the summary is written. You can't reopen it.",
                actions: [
                    NoticeAction("End the night", kind: .destructive) {
                        // This screen turns into the summary as the night ends (`body`), under
                        // "Night over" (`NightOverHost`).
                        appState.endEvent(eventId)
                    },
                    NoticeAction("Keep going", kind: .quiet)
                ]
            ))
        }
        // The "Heads up" and "Water break" notices after a drink are shown by RootView,
        // so they appear wherever the drink was added, not only on this screen.
        .sheet(item: $pendingDrink) { warning in
            OverLimitWarningSheet(
                warning: warning,
                onDrinkAnyway: {
                    logDrink(warning.drinkType, size: warning.size, eventId: eventId)
                    pendingDrink = nil
                },
                onAddWater: {
                    appState.addWater(eventId: eventId)
                    pendingDrink = nil
                },
                onAddSnack: {
                    pendingDrink = nil
                    showFoodSheet = true
                },
                onWait: { pendingDrink = nil },
                onCancel: { pendingDrink = nil }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showStats) {
            NightStatsSheet(eventId: eventId, opensAtTimeline: false)
                .environmentObject(appState)
        }
    }

    /// The glass, the three buttons and tonight's log. A list, so the log can be swiped.
    private func nightList(event: NightEvent, bacLimit: Double) -> some View {
        let bac = currentBAC
        let overLimit = event.drivingMode && bac >= bacLimit
        let drinks = eventEntries
        let items = logItems
        let counts = drinks.reduce(into: [String: Int]()) { $0[$1.drinkTypeId, default: 0] += $1.quantity }
        let drinkCount = drinks.reduce(0) { $0 + $1.quantity }

        return List {
            // DO NOT DRIVE banner
            if overLimit {
                DriveWarningBanner(bac: bac, bacLimit: bacLimit, beta: BACCalculator.eliminationRate(profile: appState.userProfile))
                    .nightRow()
            }

            NightGlass(
                bac: bac,
                profile: appState.userProfile,
                limit: event.drivingMode ? bacLimit : nil,
                pours: drinkCount,
                height: min(250, max(190, screenHeight * 0.32)),
                isOnScreen: router.selectedTab == .home
            )
            .nightRow()

            // Ceiling reached nudge
            if let target = event.targetBAC, bac >= target {
                TargetBACBanner(bac: bac, target: target)
                    .nightRow()
            }

            VStack(spacing: 8) {
                NightDial(
                    drinks: dialDrinks,
                    counts: counts,
                    onPick: { drink, size in handleDrinkTap(drink, size: size, event: event, bacLimit: bacLimit) }
                )
                // The hint until there is a drink to time, and whenever the guide points here.
                if let latest = latestDrink, guideTarget != .drinks {
                    DrinkTimeBar(title: latest.title, time: latest.time,
                                 isOnScreen: router.selectedTab == .home)
                        .padding(.top, 4)
                } else {
                    Text("Tap to log. Hold for sizes.")
                        .font(.footnote)
                        .foregroundStyle(guideTarget == .drinks ? AppColors.accentWarm : AppColors.textTertiary)
                }
            }
            .padding(.vertical, 6)
            .guideHighlight(guideTarget == .drinks)
            .nightRow()
            .id(Self.drinkPickerAnchor)

            NightActionRow(
                onAllDrinks: { showDrawer = true },
                onWater: { appState.addWater(eventId: eventId) },
                onFood: { showFoodSheet = true },
                onEnd: { showEndConfirm = true },
                guideTarget: guideTarget
            )
            .nightRow()

            logHeader(drinkCount: drinkCount, isEmpty: items.isEmpty)
                .nightRow()

            ForEach(items) { item in
                logRow(item, latestDrinkId: drinks.first?.id)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: items.map(\.id))
        // With the room under the tab bar, so the glass is one size whether it shows or not.
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height + $0.safeAreaInsets.bottom }) { screenHeight = $0 }
    }

    private func logHeader(drinkCount: Int, isEmpty: Bool) -> some View {
        let balance = eventWater.count - drinkCount
        let balanceText = balance > 0 ? "+\(balance)" : "\(balance)"
        let balanceColor: Color = balance < 0 ? AppColors.danger : (balance > 0 ? AppColors.success : AppColors.textSecondary)
        let calories = appState.showsCalories ? " · \(Int(appState.totalCalories(for: eventId))) cal" : ""

        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center) {
                Text("Tonight")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(AppColors.text)
                Spacer()
                Button { explainHydration() } label: {
                    HStack(spacing: 4) {
                        Text("\(drinkCount) \(drinkCount == 1 ? "drink" : "drinks")\(calories) ·")
                        Text("water \(balanceText)")
                            .foregroundStyle(balanceColor)
                        Image(systemName: "info.circle")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Explains the water number")
            }
            Text(isEmpty ? "Nothing yet. Tap a drink above." : "Swipe left to delete. Tap a drink to edit it.")
                .font(.footnote)
                .foregroundStyle(AppColors.textTertiary)
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private func explainHydration() {
        NoticeCenter.shared.show(Notice(
            icon: "drop.fill",
            tone: .water,
            title: "Hydration goal",
            message: "Aim for one glass of water per drink you log. The number is glasses of water logged minus drinks logged.",
            actions: [NoticeAction("Got it")]
        ))
    }

    private func logRow(_ item: NightLogItem, latestDrinkId: String?) -> some View {
        Group {
            if case .drink(let entry) = item {
                Button { showEditEntry = entry } label: {
                    NightLogRow(
                        item: item,
                        drinkType: appState.allDrinkTypes.first { $0.id == entry.drinkTypeId },
                        isLatestDrink: entry.id == latestDrinkId
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edits this drink")
            } else {
                NightLogRow(item: item, drinkType: nil, isLatestDrink: false)
            }
        }
        .padding(.horizontal)
        .nightRow(vertical: 3)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { remove(item) } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    /// Takes one thing out of the night, with a few seconds to bring it back.
    private func remove(_ item: NightLogItem) {
        let state = appState
        let name: String
        let undo: () -> Void
        switch item {
        case .drink(let entry):
            name = state.allDrinkTypes.first { $0.id == entry.drinkTypeId }?.name ?? "Drink"
            state.deleteEntry(entry.id)
            undo = { state.restoreEntry(entry) }
        case .water(let entry):
            name = "Water"
            state.deleteWaterEntry(entry.id)
            undo = { state.restoreWaterEntry(entry) }
        case .food(let entry):
            name = entry.type.displayName
            state.deleteFoodEntry(entry.id)
            undo = { state.restoreFoodEntry(entry) }
        }
        Haptics.shared.play(.light)
        ToastCenter.shared.show(Toast(
            icon: "trash",
            tone: .danger,
            message: "\(name) removed",
            action: ToastAction("Undo", handler: undo)
        ))
    }

    private var addedToast: some View {
        VStack {
            if let undoEntry = appState.undoEntry, undoEntry.eventId == eventId {
                let dt = appState.allDrinkTypes.first { $0.id == undoEntry.drinkTypeId }
                DrinkToast(
                    drinkName: dt?.name ?? "Drink",
                    symbol: dt?.sfSymbol ?? "cup.and.saucer.fill",
                    onUndo: { appState.undoLastEntry() }
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            } else if let waterEntry = appState.undoWaterEntry, waterEntry.eventId == eventId {
                WaterToast(volumeMl: Int(waterEntry.volumeMl), onUndo: { appState.undoLastWaterEntry() })
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.72), value: appState.undoEntry?.id ?? appState.undoWaterEntry?.id)
    }

    private static func elapsed(from start: Date, to now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(start) / 60))
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }

    private var statsButton: some View {
        Button { showStats = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 15, weight: .semibold))
                Text("STATS")
                    .font(.system(size: 14, weight: .bold))
                    .tracking(0.5)
            }
            .foregroundStyle(Color(hex: "#5BC8FF"))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(hex: "#5BC8FF").opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 20))
        }
    }

    // MARK: - Drink tap dispatch

    private func afterDrawer(event: NightEvent, bacLimit: Double) {
        if let pick = drawerPick {
            drawerPick = nil
            handleDrinkTap(pick.drink, size: pick.size, event: event, bacLimit: bacLimit)
        }
        if wantsDrinksScreen {
            wantsDrinksScreen = false
            showDrinksScreen = true
        }
    }

    // Intercepts QuickAdd taps. If the projected BAC would cross the night's
    // ceiling (event.targetBAC) or the driving limit (event.bacLimit), present
    // a warning sheet offering water / snack / wait / drink-anyway. Otherwise
    // just log the drink.
    private func handleDrinkTap(
        _ dt: DrinkType, size: ServingSizeOption? = nil, event: NightEvent, bacLimit: Double
    ) {
        guard appState.activeEvent?.id == event.id else { return }
        let sizeOverride: ServingSizeOption? = size.flatMap { $0.volumeMl == dt.defaultVolumeMl ? nil : $0 }
        guard let warning = appState.drinkWarning(for: dt, size: sizeOverride, event: event) else {
            logDrink(dt, size: sizeOverride, eventId: event.id)
            return
        }
        pendingDrink = warning
        Haptics.shared.play(.warning)
    }

    private func logDrink(_ dt: DrinkType, size: ServingSizeOption?, eventId: String) {
        guard appState.activeEvent?.id == eventId else { return }
        appState.addDrink(
            eventId: eventId,
            drinkTypeId: dt.id,
            volumeOverride: size?.volumeMl,
            servingSizeLabel: size?.label
        )
    }
}

private extension View {
    /// A bare list row: no separator or background, and this screen's own spacing.
    func nightRow(vertical: CGFloat = 7) -> some View {
        listRowInsets(EdgeInsets(top: vertical, leading: 0, bottom: vertical, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

// MARK: - Pending warning model

struct PendingDrinkWarning: Identifiable {
    let drinkType: DrinkType
    let size: ServingSizeOption?
    let currentBAC: Double
    let projectedBAC: Double
    let threshold: Double
    let thresholdLabel: String
    let waitMinutes: Int

    var id: String { drinkType.id }
}

// MARK: - DO NOT DRIVE

/// How long until the BAC is below the driving limit, in whole hours and minutes
/// (rounded down). The night screen's "DO NOT DRIVE" banner and the Social hub card's
/// "Don't drive" row both read it, so the two never disagree.
nonisolated struct DriveCountdown: Equatable {
    let hours: Int
    let minutes: Int

    init(hoursRemaining: Double) {
        let h = Int(hoursRemaining)
        hours = h
        minutes = Int((hoursRemaining - Double(h)) * 60)
    }

    /// `bacLimit` is the driving threshold itself (`BACCalculator.drivingThreshold`).
    @MainActor
    init(bac: Double, bacLimit: Double, beta: Double) {
        self.init(hoursRemaining: BACCalculator.hoursToReduceBAC(from: bac, to: bacLimit, beta: beta))
    }

    /// Nothing left to count down: already below the limit, or under a minute to go.
    var isZero: Bool { hours == 0 && minutes == 0 }

    /// "~1h 20m", or "~20m" under an hour.
    var compactText: String {
        hours > 0 ? "~\(hours)h \(minutes)m" : "~\(minutes)m"
    }

    /// "1 hour 20 minutes" for VoiceOver, which reads "1h 20m" letter by letter.
    var spokenText: String {
        let mins = minutes == 1 ? "1 minute" : "\(minutes) minutes"
        guard hours > 0 else { return mins }
        let hrs = hours == 1 ? "1 hour" : "\(hours) hours"
        return minutes == 0 ? hrs : "\(hrs) \(mins)"
    }
}

private struct DriveWarningBanner: View {
    let bac: Double
    let bacLimit: Double
    let beta: Double

    var body: some View {
        let countdown = DriveCountdown(bac: bac, bacLimit: bacLimit, beta: beta)
        let h = countdown.hours
        let m = countdown.minutes

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "car.fill")
                    .font(.system(size: 17, weight: .semibold))
                Text("DO NOT DRIVE")
                    .font(.system(size: 17, weight: .bold))
                    .tracking(0.5)
                Spacer()
                Text(String(format: "%.3f%%", bac))
                    .font(.system(size: 15, weight: .medium, design: .monospaced))
                    .foregroundStyle(AppColors.danger.opacity(0.6))
            }
            .foregroundStyle(AppColors.danger)

            HStack(alignment: .lastTextBaseline, spacing: 0) {
                if h > 0 {
                    Text("\(h)")
                        .font(.system(size: 42, weight: .bold, design: .monospaced))
                    Text("h ")
                        .font(.system(size: 22, weight: .medium))
                        .padding(.bottom, 4)
                }
                Text("\(m)")
                    .font(.system(size: 42, weight: .bold, design: .monospaced))
                Text("m")
                    .font(.system(size: 22, weight: .medium))
                    .padding(.bottom, 4)
                Spacer()
                Text("estimated time\nbelow limit")
                    .font(.system(size: 15))
                    .foregroundStyle(AppColors.danger.opacity(0.6))
                    .multilineTextAlignment(.trailing)
                    .lineSpacing(2)
            }
            .foregroundStyle(AppColors.danger)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(AppColors.danger.opacity(0.1))
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(AppColors.danger.opacity(0.35), lineWidth: 1))
        .padding(.horizontal)
    }
}

// MARK: - Target BAC Banner

private struct TargetBACBanner: View {
    let bac: Double
    let target: Double

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "target")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(AppColors.accent)

            VStack(alignment: .leading, spacing: 3) {
                Text("You've reached your ceiling")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                HStack(spacing: 4) {
                    Text(String(format: "%.3f%%", bac))
                        .font(.system(size: 14, weight: .medium, design: .monospaced))
                        .foregroundStyle(AppColors.accent)
                    Text("·")
                        .foregroundStyle(AppColors.textTertiary)
                    Text(String(format: "ceiling %.2f%%", target))
                        .font(.system(size: 14))
                        .foregroundStyle(AppColors.textTertiary)
                }
            }
            Spacer()
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(AppColors.accent.opacity(0.1))
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(AppColors.accent.opacity(0.3), lineWidth: 1))
        .padding(.horizontal)
    }
}

// MARK: - Drink toast

private struct DrinkToast: View {
    let drinkName: String
    let symbol: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(AppColors.accent.opacity(0.18))
                    .frame(width: 40, height: 40)
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(AppColors.accent)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(drinkName)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                Text("added to your night")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.55))
            }

            Spacer()

            Button("Undo", action: onUndo)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppColors.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AppColors.accent.opacity(0.15), in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 22)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 22)
                .fill(
                    LinearGradient(
                        colors: [AppColors.accent.opacity(0.22), AppColors.accent.opacity(0.04)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(AppColors.accent.opacity(0.35), lineWidth: 1)
        }
        .shadow(color: AppColors.accent.opacity(0.35), radius: 16, x: 0, y: 6)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }
}

private struct WaterToast: View {
    let volumeMl: Int
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(AppColors.water.opacity(0.18))
                    .frame(width: 40, height: 40)
                Image(systemName: "drop.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(AppColors.water)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Water (\(volumeMl)ml)")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                Text("stay hydrated 💧")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.55))
            }

            Spacer()

            Button("Undo", action: onUndo)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppColors.water)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AppColors.water.opacity(0.15), in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 22)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 22)
                .fill(
                    LinearGradient(
                        colors: [AppColors.water.opacity(0.22), AppColors.water.opacity(0.04)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(AppColors.water.opacity(0.35), lineWidth: 1)
        }
        .shadow(color: AppColors.water.opacity(0.35), radius: 16, x: 0, y: 6)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }
}

// MARK: - Over-Limit Warning Sheet

struct OverLimitWarningSheet: View {
    let warning: PendingDrinkWarning
    let onDrinkAnyway: () -> Void
    let onAddWater: () -> Void
    let onAddSnack: () -> Void
    let onWait: () -> Void
    let onCancel: () -> Void

    var body: some View {
        let stage = IntoxicationStage.stage(for: warning.projectedBAC)
        let over  = max(0, warning.projectedBAC - warning.threshold)

        VStack(spacing: 0) {

            // Header
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(stage.color)
                    .padding(.top, 24)

                Text("Heads up")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(AppColors.text)

                Text(warning.thresholdLabel == "driving limit"
                     ? "With this \(warning.drinkType.name) your BAC is estimated to reach the edge of your driving limit."
                     : "This \(warning.drinkType.name) would push you past \(warning.thresholdLabel).")
                    .font(.system(size: 17))
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            // BAC delta row
            HStack(spacing: 18) {
                bacBlock(label: "Now",
                         value: warning.currentBAC,
                         color: AppColors.textSecondary)
                Image(systemName: "arrow.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(AppColors.textTertiary)
                bacBlock(label: "Peak ahead",
                         value: warning.projectedBAC,
                         color: stage.color)
                Image(systemName: "minus")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(AppColors.textTertiary)
                bacBlock(label: warning.thresholdLabel == "driving limit" ? "Warn at" : "Ceiling",
                         value: warning.threshold,
                         color: AppColors.textSecondary)
            }
            .padding(.vertical, 22)

            Text(String(format: "That's %.3f%% over.", over))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(stage.color)
                .padding(.bottom, 16)

            // Actions
            VStack(spacing: 10) {
                actionButton(
                    title: "Wait ~\(warning.waitMinutes) min",
                    subtitle: "Your body burns it off — then this drink is in range",
                    icon: "hourglass",
                    tint: AppColors.accent,
                    onTap: onWait
                )

                actionButton(
                    title: "Add a glass of water",
                    subtitle: "Doesn't lower BAC, but paces the night",
                    icon: "drop.fill",
                    tint: AppColors.water,
                    onTap: onAddWater
                )

                actionButton(
                    title: "Grab a snack",
                    subtitle: "Slows absorption of any drink you have next",
                    icon: "fork.knife",
                    tint: .orange,
                    onTap: onAddSnack
                )

                Button(action: onDrinkAnyway) {
                    Text("Drink anyway")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AppColors.danger)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .stroke(AppColors.danger.opacity(0.4), lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button("Cancel", action: onCancel)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(AppColors.textSecondary)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity)
        .background(AppColors.background.ignoresSafeArea())
    }

    private func bacBlock(label: String, value: Double, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(String(format: "%.3f", value))
                .font(.system(size: 20, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
            Text(label.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(AppColors.textTertiary)
        }
    }

    private func actionButton(title: String,
                              subtitle: String,
                              icon: String,
                              tint: Color,
                              onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.15), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AppColors.text)
                    Text(subtitle)
                        .font(.system(size: 14))
                        .foregroundStyle(AppColors.textTertiary)
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppColors.textTertiary)
            }
            .padding(12)
            .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(tint.opacity(0.18), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

