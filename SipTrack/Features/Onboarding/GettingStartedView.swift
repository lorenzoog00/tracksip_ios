import SwiftUI

/// The row on Nights that opens Getting Started, while a step is left.
struct GettingStartedCard: View {
    @Environment(ProfileStore.self) private var profile
    @AppStorage private var progress: Int

    init(userID: String) {
        _progress = AppStorage(wrappedValue: 0, SetupStep.progressKey(userID: userID))
    }

    var body: some View {
        let remaining = SetupStep.remaining(in: progress, showsCalories: profile.showsCalories).count
        let total = SetupStep.steps(showsCalories: profile.showsCalories).count
        if remaining > 0 {
            DSListGroup {
                NavigationLink(value: Route.gettingStarted) {
                    DSListRow(String(localized: "Get started with Tracksip"),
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
    @Environment(NightStore.self) private var nights
    @Environment(ProfileStore.self) private var profile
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
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.88).combined(with: .opacity))
                    } else {
                        checklist
                    }
                }
                .padding(.horizontal, DSSpacing.m)
                .padding(.vertical, DSSpacing.l)
            }
            .onChange(of: expandedStep) { _, step in
                guard let step else { return }
                withAnimation(motion) {
                    scroll.scrollTo(step, anchor: .top)
                }
            }
        }
        .background(DSColor.background.ignoresSafeArea())
        .navigationTitle("Getting Started")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if expandedStep == .calories && !profile.showsCalories { expandedStep = remaining.first }
        }
        .sheet(item: $newNightGuide) { target in
            NewNightScreen(guideTarget: target)
        }
    }

    /// The rows and the scroll to the one that opened, on one curve so they move as one. Under
    /// Reduce Motion both jump: a fade would slide the rows while the page is already there.
    private var motion: Animation? { reduceMotion ? nil : DSMotion.settle }
    private var steps: [SetupStep] { SetupStep.steps(showsCalories: profile.showsCalories) }
    private var remaining: [SetupStep] {
        SetupStep.remaining(in: progress, showsCalories: profile.showsCalories)
    }

    // MARK: - The list

    private var checklist: some View {
        let total = steps.count
        let done = total - remaining.count
        return VStack(alignment: .leading, spacing: DSSpacing.l) {
            OnboardingHeading(title: done == total ? String(localized: "You're set up") : String(localized: "Make Tracksip yours"),
                              message: String(localized: "Tap a link, then check off the step."))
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
                withAnimation(motion) {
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
                    Text(step.explanation)
                        .dsText(.body)
                        .foregroundStyle(DSColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    links(for: step)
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
    private func links(for step: SetupStep) -> some View {
        switch step {
        case .water:
            guideLink(String(localized: "Show me water reminders"), to: .guidedProfile(.water))
        case .calories:
            guideLink(String(localized: "Show me calories per serving"), to: .guidedDrinkCalories)
            guideLink(String(localized: "Show me the nightly calorie limit"), to: .guidedProfile(.calories))
        case .analysis:
            guideLink(String(localized: "Show me where to enable AI reports"), to: .guidedProfile(.analysis))
        case .firstNight:
            nightLink(String(localized: "Show me where to log water"), to: .water)
        case .logDrink:
            nightLink(String(localized: "Show me where to log a drink"), to: .drinks)
        }
    }

    /// Into the live night; without one, how to start a night, with the same place marked.
    @ViewBuilder
    private func nightLink(_ title: String, to target: EventGuideTarget) -> some View {
        if let active = nights.activeEvent {
            guideLink(title, to: .guidedEvent(active.id, target))
        } else {
            Button { newNightGuide = target } label: {
                GuideLinkLabel(title: String(localized: "Show me how to start a night"))
            }
            .buttonStyle(DSPlainButtonStyle())
        }
    }

    @ViewBuilder
    private func guideLink(_ title: String, to route: Route) -> some View {
        Group {
            if host.pushes(route) {
                NavigationLink(value: route) {
                    GuideLinkLabel(title: title)
                }
            } else {
                // The night screen from another tab: switch to Nights and open it there, as
                // the live night pill does.
                Button { router.pendingEventRoute = route } label: {
                    GuideLinkLabel(title: title)
                }
            }
        }
        .buttonStyle(DSPlainButtonStyle())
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
        let result = SetupStep.checkingOff(step, in: progress, showsCalories: profile.showsCalories)
        withAnimation(motion) {
            progress = result.progress
            expandedStep = result.next
        } completion: {
            // Once the bar is full and the last check is on the list.
            guard result.finishedList else { return }
            withAnimation(reduceMotion ? DSMotion.fade : DSMotion.travel) { showCelebration = true }
        }
        playHaptic(result.finishedList ? .success : .selection)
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
