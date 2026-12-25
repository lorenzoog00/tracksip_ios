import SwiftUI

/// The guided sign-up, for a signed-in account that hasn't finished it: one flow under a
/// progress bar. (1) a username and an optional photo, (2) sex and weight, with height and
/// birth year behind "Add height and birth year", (3) the disclaimer and Coach, (4) a
/// phone number, with "Not now". Steps already done are skipped (`GuidedSetup.steps`), and
/// it ends on Social.
struct OnboardingView: View {
    @Environment(ProfileStore.self) private var profileStore
    @Environment(SessionStore.self) private var session
    @Environment(Router.self) private var router
    @EnvironmentObject private var friends: FriendsStore
    @EnvironmentObject private var firebase: FirebaseManager

    /// This account's steps, fixed once known so the bar never jumps. Nil until Social's
    /// first answer says whether there is a username (at most `GuidedSetup.planWait`).
    @State private var plan: [SignUpStep]?
    @State private var index = 0
    @State private var finished = false

    /// The body step's fields, held here so Back from the disclaimer finds them as typed.
    @State private var entry = AboutYouEntry()
    /// The body step was saved in this run: written again when the flow finishes.
    @State private var savedBody = false

    /// Set by the disclaimer's accept, with its Coach switch (on unless turned off there).
    @State private var disclaimerAcceptedAt: Date?
    @State private var coachOn = true

    /// `plan` and `index` are given only by the screenshot tests, to draw one step.
    init(plan: [SignUpStep]? = nil, index: Int = 0) {
        _plan = State(initialValue: plan)
        _index = State(initialValue: index)
    }

    var body: some View {
        ZStack {
            DSColor.background.ignoresSafeArea()
            if let plan, index < plan.count {
                VStack(spacing: 0) {
                    OnboardingProgressBar(count: plan.count, current: index,
                                          onBack: GuidedSetup.canGoBack(from: index, in: plan) ? { index -= 1 } : nil)
                    step(plan[index])
                        .id(plan[index])
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                }
            } else {
                // The same screen as the cloud restore just before, then it fades into step one.
                RestoringProfileView()
            }
        }
        .animation(DSMotion.fade, value: plan)
        .animation(DSMotion.fade, value: index)
        .task { await preparePlan() }
    }

    @ViewBuilder
    private func step(_ step: SignUpStep) -> some View {
        switch step {
        case .username:
            ChooseUsernameView(mode: .create, onClaimed: { advance() }, onSkip: { advance() })
        case .body:
            AboutYouStep(entry: $entry) { saveBody() }
        case .disclaimer:
            DisclaimerView { on in acceptDisclaimer(coachOn: on) }
        case .phone:
            AddPhoneView { added in
                // Answered here, so Social doesn't ask again.
                if let uid = firebase.currentUserId() {
                    PhonePrompt.markDismissed(uid: uid)
                }
                if added { friends.clearContactCache() }
                advance()
            }
        }
    }

    // MARK: - Flow

    /// Waits for Social's first answer (is there a username?) and the cloud profile, then
    /// fixes the steps. Writes nothing itself, unless nothing is left to ask.
    private func preparePlan() async {
        guard plan == nil else { return }
        let stillHere = await GuidedSetup.waitForPlan {
            (friends.profileLoaded || friends.profileFailed) && !session.isRestoringCloudProfile
        }
        guard stillHere, plan == nil else { return }
        let uid = firebase.currentUserId() ?? ""
        let profile = profileStore.userProfile
        let steps = GuidedSetup.steps(
            profileKnown: friends.profileLoaded,
            hasUsername: friends.myProfile != nil,
            bodyDone: !uid.isEmpty && GuidedSetupProgress.bodyDone(uid: uid),
            disclaimerAccepted: profile.disclaimerAcceptedAt != nil,
            phoneDone: firebase.phoneNumber != nil || (!uid.isEmpty && PhonePrompt.isDismissed(uid: uid))
        )
        entry.sex = profile.sex
        index = 0
        plan = steps
        if steps.isEmpty { finish() }
    }

    private func advance() {
        guard let plan else { return }
        if index + 1 < plan.count {
            index += 1
        } else {
            finish()
        }
    }

    private func saveBody() {
        let year = Calendar.current.component(.year, from: Date())
        guard entry.isValid(currentYear: year) else { return }
        profileStore.updateSetting { entry.write(to: &$0, currentYear: year) }
        savedBody = true
        if let uid = firebase.currentUserId() { GuidedSetupProgress.markBodyDone(uid: uid) }
        advance()
    }

    private func acceptDisclaimer(coachOn on: Bool) {
        let acceptedAt = Date()
        coachOn = on
        disclaimerAcceptedAt = acceptedAt
        // Chosen on the disclaimer, next to what Coach shares with Anthropic.
        profileStore.updateSetting { profile in
            profile.disclaimerAcceptedAt = acceptedAt
            profile.aiReportsEnabled = on
        }
        if let uid = session.currentUserId { CoachIntro.markAnswered(uid: uid) }
        advance()
    }

    /// Marks the account set up and opens Social. What this run's steps saved is written
    /// again: a cloud pull that landed mid-flow replaces the local profile with the
    /// account's, which may not have had those writes yet.
    private func finish() {
        guard !finished else { return }
        finished = true
        var profile = profileStore.userProfile
        if savedBody {
            entry.write(to: &profile, currentYear: Calendar.current.component(.year, from: Date()))
        }
        if let disclaimerAcceptedAt {
            profile.disclaimerAcceptedAt = disclaimerAcceptedAt
            profile.aiReportsEnabled = coachOn
        }
        profile.onboardingComplete = true
        router.selectedTab = .social
        profileStore.update(profile)
    }
}
