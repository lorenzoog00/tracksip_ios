import SwiftUI

/// A step of the Getting Started checklist. (Not `SignUpStep`: that is the guided sign-up's.)
enum SetupStep: Int, CaseIterable, Identifiable {
    case water = 0
    case calories = 1
    case analysis = 2
    case firstNight = 3
    case logDrink = 4

    var id: Self { self }
    var flag: Int { 1 << rawValue }

    var title: String {
        switch self {
        case .water: return "Water reminders"
        case .calories: return "Drink calories"
        case .analysis: return "AI night analysis"
        case .firstNight: return "Track your first night"
        case .logDrink: return "Log a drink"
        }
    }

    var icon: String {
        switch self {
        case .water: return "drop.fill"
        case .calories: return "flame.fill"
        case .analysis: return "sparkles"
        case .firstNight: return "moon.stars.fill"
        case .logDrink: return "wineglass.fill"
        }
    }

    static func progressKey(userID: String) -> String {
        "getting-started.v1.\(userID)"
    }

    /// The steps on the list, without the calorie one for people who have turned calories off.
    static func steps(showsCalories: Bool) -> [Self] {
        showsCalories ? allCases : allCases.filter { $0 != .calories }
    }

    static func remaining(in progress: Int, showsCalories: Bool) -> [Self] {
        steps(showsCalories: showsCalories).filter { progress & $0.flag == 0 }
    }
}

/// The row on Nights that opens Getting Started, while a step is left.
struct GettingStartedCard: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage private var progress: Int

    init(userID: String) {
        _progress = AppStorage(wrappedValue: 0, SetupStep.progressKey(userID: userID))
    }

    var body: some View {
        let remaining = SetupStep.remaining(in: progress, showsCalories: appState.showsCalories).count
        let total = SetupStep.steps(showsCalories: appState.showsCalories).count
        if remaining > 0 {
            DSListGroup {
                NavigationLink(value: Route.gettingStarted) {
                    DSListRow("Get started with Tracksip",
                              subtitle: Text("\(total - remaining) of \(total) steps complete"),
                              accessory: .chevron, leading: {
                        DSIconTile(systemName: "checklist")
                    })
                }
                .buttonStyle(.dsListRow)
            }
        }
    }
}

/// Getting Started: five things to set up, each with a link to where it is done and "Mark
/// done". A celebration replaces the list when the last one is checked off.
struct GettingStartedView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.playHaptic) private var playHaptic
    @AppStorage private var progress: Int
    @State private var expandedStep: SetupStep?
    @State private var newNightGuide: EventGuideTarget?
    @State private var showCelebration = false
    @AccessibilityFocusState private var celebrationFocused: Bool
    /// The stack this page is on. On Social, "Show me where to log…" opens the night on
    /// Nights instead of pushing it here.
    private let host: RouteHost

    init(userID: String, host: RouteHost = .nights) {
        self.host = host
        let key = SetupStep.progressKey(userID: userID)
        _progress = AppStorage(wrappedValue: 0, key)
        // The calorie step can't open first when it is off the list, but this comes before
        // the view knows: `onAppear` opens the next one.
        _expandedStep = State(initialValue: SetupStep.remaining(in: UserDefaults.standard.integer(forKey: key),
                                                                showsCalories: true).first)
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.l) {
                    if showCelebration {
                        celebration
                            .transition(reduceMotion ? .identity : .scale(scale: 0.88).combined(with: .opacity))
                    } else {
                        checklist
                    }
                }
                .padding(.horizontal, DSSpacing.m)
                .padding(.vertical, DSSpacing.l)
            }
            .onChange(of: expandedStep) { _, step in
                guard let step else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                    scroll.scrollTo(step, anchor: .top)
                }
            }
        }
        .background(DSColor.background.ignoresSafeArea())
        .navigationTitle("Getting Started")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if expandedStep == .calories && !appState.showsCalories { expandedStep = remaining.first }
        }
        .sheet(item: $newNightGuide) { target in
            CreateEventView(guideTarget: target)
        }
    }

    private var steps: [SetupStep] { SetupStep.steps(showsCalories: appState.showsCalories) }
    private var remaining: [SetupStep] {
        SetupStep.remaining(in: progress, showsCalories: appState.showsCalories)
    }

    // MARK: - The list

    private var checklist: some View {
        let total = steps.count
        let done = total - remaining.count
        return VStack(alignment: .leading, spacing: DSSpacing.l) {
            OnboardingHeading(title: done == total ? "You're set up" : "Make Tracksip yours",
                              message: "Tap a link, then check off the step.")
            ProgressView(value: Double(done), total: Double(total)) {
                Text("\(done) of \(total) steps complete")
                    .dsText(.footnote, weight: .semibold)
                    .foregroundStyle(DSColor.textSecondary)
            }
            .tint(DSColor.textPrimary)

            DSListGroup {
                ForEach(steps) { step in
                    stepRow(step)
                        .id(step)
                }
            }
        }
    }

    private func stepRow(_ step: SetupStep) -> some View {
        let isComplete = progress & step.flag != 0
        let isExpanded = expandedStep == step
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    expandedStep = isExpanded ? nil : step
                }
            } label: {
                DSListRow(step.title, accessory: .symbol(isExpanded ? "chevron.up" : "chevron.down"), leading: {
                    DSIconTile(systemName: isComplete ? "checkmark" : step.icon,
                               tint: isComplete ? DSColor.success : nil)
                })
            }
            .buttonStyle(.dsListRow)
            .accessibilityValue(isComplete ? Text("Complete") : Text("Incomplete"))
            .accessibilityHint(isExpanded ? Text("Hides the step") : Text("Shows the step"))

            if isExpanded {
                VStack(alignment: .leading, spacing: DSSpacing.s) {
                    controls(for: step)
                    if !isComplete {
                        Button("Mark done") { complete(step) }
                            .buttonStyle(.dsPill(.primary))
                    }
                }
                .padding(.horizontal, DSSpacing.m)
                .padding(.bottom, DSSpacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func controls(for step: SetupStep) -> some View {
        switch step {
        case .water:
            explanation("Set an interval, like 25 minutes. Logging water restarts the timer.")
            guideLink("Show me water reminders", to: .guidedProfile(.water))
        case .calories:
            explanation("Enter calories per serving from the label, or set a nightly calorie warning.")
            guideLink("Show me calories per serving", to: .guidedDrinkCalories)
            guideLink("Show me the nightly calorie limit", to: .guidedProfile(.calories))
        case .analysis:
            explanation("Turn on AI reports to review your drinking pace in the night summary.")
            guideLink("Show me where to enable AI reports", to: .guidedProfile(.analysis))
        case .firstNight:
            explanation("Start a night to track drinks, water and food. End it to see your summary.")
            if let active = appState.activeEvent {
                guideLink("Show me where to log water", to: .guidedEvent(active.id, .water))
            } else {
                startNightLink(for: .water)
            }
        case .logDrink:
            explanation("Tap to log. Hold any drink for Standard, Large, or Other (mL).")
            if let active = appState.activeEvent {
                guideLink("Show me where to log a drink", to: .guidedEvent(active.id, .drinks))
            } else {
                startNightLink(for: .drinks)
            }
        }
    }

    private func explanation(_ text: String) -> some View {
        Text(text)
            .dsText(.body)
            .foregroundStyle(DSColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func startNightLink(for target: EventGuideTarget) -> some View {
        Button { newNightGuide = target } label: {
            GuideLinkLabel(title: "Show me how to start a night")
        }
        .buttonStyle(DSPlainButtonStyle())
    }

    @ViewBuilder
    private func guideLink(_ title: String, to route: Route) -> some View {
        if host.pushes(route) {
            NavigationLink(value: route) {
                GuideLinkLabel(title: title)
            }
            .buttonStyle(DSPlainButtonStyle())
        } else {
            // The night screen from another tab: switch to Nights and open it there, as
            // the live night pill does.
            Button {
                router.pendingEventRoute = route
            } label: {
                GuideLinkLabel(title: title)
            }
            .buttonStyle(DSPlainButtonStyle())
        }
    }

    // MARK: - All done

    private var celebration: some View {
        VStack(spacing: DSSpacing.m) {
            Image(systemName: "checkmark.seal.fill")
                .dsText(.display)
                .foregroundStyle(DSColor.success)
                .padding(DSSpacing.l)
                .background(DSColor.surfaceRaised, in: Circle())
                .accessibilityHidden(true)
            Text("You did it!")
                .dsText(.largeTitle)
                .foregroundStyle(DSColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($celebrationFocused)
            Text("Your setup is complete. Tracksip is ready for your next night out.")
                .dsText(.body)
                .foregroundStyle(DSColor.textSecondary)
            Button("Done") { dismiss() }
                .buttonStyle(.dsPrimary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(DSSpacing.l)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .onAppear { celebrationFocused = true }
    }

    private func complete(_ step: SetupStep) {
        let wasIncomplete = !self.remaining.isEmpty
        let updatedProgress = progress | step.flag
        let remaining = SetupStep.remaining(in: updatedProgress, showsCalories: appState.showsCalories)
        let justFinished = wasIncomplete && remaining.isEmpty

        withAnimation(reduceMotion ? nil : .spring(duration: 0.42)) {
            progress = updatedProgress
            expandedStep = remaining.first
            if justFinished { showCelebration = true }
        }
        playHaptic(justFinished ? .success : .selection)
    }
}

/// A Getting Started link: where to go to do the step.
private struct GuideLinkLabel: View {
    let title: String

    var body: some View {
        Label(title, systemImage: "arrow.up.right")
            .dsText(.body, weight: .semibold)
            .foregroundStyle(DSColor.textPrimary)
            .multilineTextAlignment(.leading)
            .frame(minHeight: DSSize.touchTarget, alignment: .leading)
            .contentShape(Rectangle())
    }
}
