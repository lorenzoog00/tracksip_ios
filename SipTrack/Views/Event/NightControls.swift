import SwiftUI

// The night screen's controls under the ring: the time with the latest drink, All drinks,
// Water, Food and End, the night's log and the All drinks drawer.

// MARK: - Time with this drink

/// How far the night's latest drink is into the time it usually takes
/// (`DrinkType.drinkingMinutes`).
nonisolated struct DrinkTime: Equatable {
    let startedAt: Date
    let minutes: Double

    /// 0 as the drink is logged, 1 once its time is up.
    func share(at now: Date) -> Double {
        guard minutes > 0 else { return 1 }
        return min(1, max(0, now.timeIntervalSince(startedAt) / (minutes * 60)))
    }

    /// Where a share is, in words: the bar shows no numbers.
    static func word(_ share: Double) -> String {
        switch share {
        case ..<0.3: return "Just started"
        case ..<0.7: return "Halfway"
        case ..<1: return "Almost there"
        default: return "No rush"
        }
    }

    /// "Your gin & tonic": the app's own drinks in lower case, the rest as they were typed.
    static func title(name: String, isPreset: Bool) -> String {
        let isAllCaps = name == name.uppercased()
        return "Your \(isPreset && !isAllCaps ? name.lowercased() : name)"
    }
}

/// A bar that fills over the time of the night's latest drink, with a turtle walking along
/// it: go slow. Its time up, the turtle sleeps in its shell until the next drink sends it
/// back to the start.
struct DrinkTimeBar: View {
    let title: String
    let time: DrinkTime
    let isOnScreen: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The share on screen. 0 at first, so the turtle walks in to its place.
    @State private var shown = 0.0
    @State private var walksBack = false

    private var isAsleep: Bool { shown >= 1 }

    var body: some View {
        VStack(spacing: 7) {
            bar
            HStack(spacing: 12) {
                Text(title)
                    .foregroundStyle(AppColors.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(DrinkTime.word(shown))
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColors.accent)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            .font(.subheadline)
            .minimumScaleFactor(0.8)
        }
        .padding(.horizontal)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(DrinkTime.word(shown))
        .task(id: time) { await follow() }
    }

    private var bar: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let half = DrinkTurtle.size.width / 2
            // The middle of the turtle, which stays within the bar's ends.
            let middle = half + max(0, width - 2 * half) * CGFloat(shown)
            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .frame(width: width, height: 9)
                    .offset(y: DrinkTurtle.size.height - 1)
                Capsule()
                    .fill(AppColors.accent)
                    .frame(width: isAsleep ? width : middle, height: 9)
                    .offset(y: DrinkTurtle.size.height - 1)
                DrinkTurtle(isAsleep: isAsleep, isMoving: isOnScreen && !reduceMotion)
                    .scaleEffect(x: walksBack ? -1 : 1)
                    .offset(x: middle - half)
            }
        }
        .frame(height: DrinkTurtle.size.height + 8)
    }

    /// Takes the turtle to where the drink is and keeps it there.
    private func follow() async {
        walksBack = false
        let now = time.share(at: Date())
        if reduceMotion {
            shown = now
        } else if now < shown - 0.02 {
            walksBack = true
            withAnimation(.easeInOut(duration: 1.2)) { shown = now }
            try? await Task.sleep(for: .seconds(1.2))
            walksBack = false
        } else {
            withAnimation(.easeOut(duration: 0.7)) { shown = now }
        }
        // A step too small to see, but never more than one a second.
        let step = min(10, max(1, time.minutes * 60 / 200))
        while !Task.isCancelled, shown < 1 {
            try? await Task.sleep(for: .seconds(step))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : Animation.linear(duration: 1)) {
                shown = time.share(at: Date())
            }
        }
    }
}

/// The turtle, seen from its right side.
private struct DrinkTurtle: View {
    let isAsleep: Bool
    let isMoving: Bool

    static let size = CGSize(width: 36, height: 30)

    private static let skin = Color(hex: "#7BED9F")
    private static let shellLines = Color(hex: "#14804A")

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !isMoving)) { context in
            let clock = isMoving ? context.date.timeIntervalSinceReferenceDate : 0
            let step = isAsleep ? 0 : sin(clock * 5)
            ZStack {
                Group {
                    leg(x: 10.5, swing: step)
                    leg(x: 22.5, swing: -step)
                }
                .offset(y: isAsleep ? -5 : 0)
                head
                    .offset(y: CGFloat(step) * 0.7)
                    .offset(x: isAsleep ? -12 : 0, y: isAsleep ? 2 : 0)
                shell
                    .rotationEffect(.degrees(step * 1.5))
                    // Breathing.
                    .scaleEffect(y: isAsleep ? 1 + 0.04 * sin(clock * 1.6) : 1, anchor: .bottom)
                if isAsleep {
                    snore(clock: clock)
                        .transition(.opacity)
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
        }
        // Into the shell and out of it.
        .animation(isMoving ? .spring(response: 0.5, dampingFraction: 0.7) : nil, value: isAsleep)
        .accessibilityHidden(true)
    }

    private func leg(x: CGFloat, swing: Double) -> some View {
        RoundedRectangle(cornerRadius: 2.2)
            .fill(Self.skin)
            .frame(width: 5, height: 7)
            .rotationEffect(.degrees(swing * 16), anchor: .top)
            .position(x: x, y: 26)
    }

    private var head: some View {
        ZStack {
            Capsule()
                .fill(Self.skin)
                .frame(width: 11, height: 5)
                .rotationEffect(.degrees(-25))
                .position(x: 27.5, y: 22)
            Circle()
                .fill(Self.skin)
                .frame(width: 8, height: 8)
                .position(x: 31, y: 19)
            Circle()
                .fill(AppColors.background)
                .frame(width: 2, height: 2)
                .position(x: 32.5, y: 18)
        }
    }

    private var shell: some View {
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: 5, y: 25))
                path.addCurve(to: CGPoint(x: 28, y: 25),
                              control1: CGPoint(x: 5, y: 9), control2: CGPoint(x: 28, y: 9))
                path.closeSubpath()
            }
            .fill(AppColors.success)
            Path { path in
                path.move(to: CGPoint(x: 11, y: 22))
                path.addLine(to: CGPoint(x: 15, y: 17))
                path.addLine(to: CGPoint(x: 18, y: 17))
                path.addLine(to: CGPoint(x: 22, y: 22))
            }
            .stroke(Self.shellLines, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
            Capsule()
                .fill(Self.skin)
                .frame(width: 25, height: 4)
                .position(x: 16.5, y: 25.5)
        }
    }

    private func snore(clock: Double) -> some View {
        ZStack {
            Text("z")
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .opacity(0.65 + 0.35 * sin(clock * 1.6))
                .position(x: 27, y: 10)
            Text("z")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .opacity(0.65 + 0.35 * sin(clock * 1.6 - 1))
                .position(x: 33, y: 4)
        }
        .foregroundStyle(AppColors.textSecondary)
    }
}

// MARK: - All drinks, Water, Food, End

struct NightActionRow: View {
    let onAllDrinks: () -> Void
    let onWater: () -> Void
    let onFood: () -> Void
    let onEnd: () -> Void
    let guideTarget: EventGuideTarget?

    var body: some View {
        HStack(spacing: 8) {
            tile("All drinks", icon: "square.grid.2x2.fill", tint: AppColors.text, action: onAllDrinks)
            tile("Water", icon: "drop.fill", tint: AppColors.water, action: onWater)
                .guideHighlight(guideTarget == .water, radius: 14)
            tile("Food", icon: "fork.knife", tint: AppColors.accent, action: onFood)
            tile("End", icon: "moon.stars.fill", tint: AppColors.danger, action: onEnd)
                .accessibilityLabel("End night")
        }
        .padding(.horizontal)
    }

    private func tile(_ label: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                Text(label)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint.opacity(0.25), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tonight's log

enum NightLogItem: Identifiable {
    case drink(DrinkEntry)
    case water(WaterEntry)
    case food(FoodEntry)

    var id: String {
        switch self {
        case .drink(let entry): "d\(entry.id)"
        case .water(let entry): "w\(entry.id)"
        case .food(let entry):  "f\(entry.id)"
        }
    }

    var timestamp: Date {
        switch self {
        case .drink(let entry): entry.timestamp
        case .water(let entry): entry.timestamp
        case .food(let entry):  entry.timestamp
        }
    }
}

struct NightLogRow: View {
    let item: NightLogItem
    /// The drink's type, for a drink.
    let drinkType: DrinkType?
    /// The latest drink counts up how long it has been in hand.
    let isLatestDrink: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.16), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(item.timestamp, style: .time)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(AppColors.textSecondary)
                if isLatestDrink, Date().timeIntervalSince(item.timestamp) < 6 * 60 * 60 {
                    HStack(spacing: 3) {
                        Image(systemName: "timer")
                        Text(item.timestamp, style: .timer)
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 52, alignment: .trailing)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                    .accessibilityElement(children: .combine)
                }
            }

            if case .drink = item {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppColors.textTertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }

    private var tint: Color {
        switch item {
        case .drink: drinkType?.color ?? AppColors.accent
        case .water: AppColors.water
        case .food:  AppColors.accent
        }
    }

    private var symbol: String {
        switch item {
        case .drink: drinkType?.sfSymbol ?? "cup.and.saucer.fill"
        case .water: "drop.fill"
        case .food:  "fork.knife"
        }
    }

    private var title: String {
        switch item {
        case .drink(let entry):
            let name = drinkType?.name ?? "Drink"
            return entry.quantity > 1 ? "\(entry.quantity) × \(name)" : name
        case .water:
            return "Water"
        case .food(let entry):
            return entry.type.displayName
        }
    }

    private var detail: String? {
        switch item {
        case .drink(let entry):
            var parts: [String] = []
            if let size = entry.servingSizeLabel { parts.append(size) }
            if let volume = entry.volumeOverrideMl ?? drinkType?.defaultVolumeMl { parts.append("\(Int(volume)) ml") }
            if let abv = entry.abvOverride ?? drinkType?.defaultAbv, abv > 0 {
                parts.append(String(format: "%.0f%%", abv))
            }
            if let comment = entry.comment, !comment.isEmpty { parts.append(comment) }
            return parts.joined(separator: " · ")
        case .water(let entry):
            return "\(Int(entry.volumeMl)) ml"
        case .food:
            return nil
        }
    }
}

// MARK: - All drinks drawer

struct NightDrinkDrawer: View {
    let event: NightEvent
    let onPick: (DrinkType, ServingSizeOption?) -> Void
    let onManage: () -> Void

    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var showNewDrink = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    DrinkPickerList(
                        event: event,
                        drinkTypes: appState.allDrinkTypes,
                        onPick: { onPick($0, nil) },
                        onPickSized: { onPick($0, $1) }
                    )
                    Button(action: onManage) {
                        Label("Manage my drinks", systemImage: "slider.horizontal.3")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppColors.accent)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical)
            }
            .background(AppColors.background)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("All drinks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New drink") { showNewDrink = true }
                }
            }
            .sheet(isPresented: $showNewDrink) {
                EditDrinkView(existing: nil)
            }
        }
        // "How many milliliters?" is a notice: it has to show over this sheet.
        .noticeHost()
    }
}
