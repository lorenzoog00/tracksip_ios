import SwiftUI

/// The guided sign-up's steps, in the order they come. (Not `SetupStep`: that is the
/// Getting Started checklist's.)
nonisolated enum SignUpStep: Hashable {
    /// A username and an optional photo (`ChooseUsernameView`).
    case username
    /// Sex and weight, with height and birth year behind "Add height and birth year".
    case body
    /// The safety disclaimer and the Coach switch (`DisclaimerView`).
    case disclaimer
    /// "Add your number", with "Not now" (`AddPhoneView`).
    case phone
}

/// Which steps a signed-in account still needs, and the rules of the body step's fields.
/// Pure, so it is tested.
nonisolated enum GuidedSetup {
    /// The steps left for this account, in order. A step already done is left out: a
    /// returning account with a username skips the first, and an accepted disclaimer
    /// means the body step came before it. With `profileKnown` false (offline, or the
    /// profile listener failed) the username is left to Social, which asks once it
    /// connects: sign-up never waits on the network for it.
    static func steps(profileKnown: Bool, hasUsername: Bool, bodyDone: Bool,
                      disclaimerAccepted: Bool, phoneDone: Bool) -> [SignUpStep] {
        var steps: [SignUpStep] = []
        if profileKnown && !hasUsername { steps.append(.username) }
        if !bodyDone && !disclaimerAccepted { steps.append(.body) }
        if !disclaimerAccepted { steps.append(.disclaimer) }
        if !phoneDone { steps.append(.phone) }
        return steps
    }

    /// Back is offered only onto the body step. A username is claimed on the server and
    /// an accepted disclaimer is saved, so going back to either would undo nothing.
    static func canGoBack(from index: Int, in plan: [SignUpStep]) -> Bool {
        guard index > 0, index < plan.count else { return false }
        return plan[index - 1] == .body
    }

    /// Kilograms, typed with a point or a comma; nil unless 30–300.
    static func weightKg(_ text: String) -> Double? {
        guard let kg = number(text), kg >= 30, kg <= 300 else { return nil }
        return kg
    }

    /// Centimetres; nil when empty or outside 100–250.
    static func heightCm(_ text: String) -> Double? {
        guard let cm = number(text), cm >= 100, cm <= 250 else { return nil }
        return cm
    }

    /// nil when empty, or not a year from 1901 up to last year.
    static func birthYear(_ text: String, currentYear: Int) -> Int? {
        guard let year = Int(text.trimmingCharacters(in: .whitespaces)),
              year > 1900, year < currentYear else { return nil }
        return year
    }

    /// An optional field left empty is fine; one holding something unreadable keeps
    /// Continue off, rather than being dropped without a word.
    static func optionalEntryIsValid(_ text: String, hasValue: Bool) -> Bool {
        text.trimmingCharacters(in: .whitespaces).isEmpty || hasValue
    }

    private static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
}

/// What the guided sign-up has saved on this phone, per account, so a step finished
/// before the app was closed isn't asked again. The disclaimer and the number are known
/// from the account itself.
enum GuidedSetupProgress {
    static func bodyDone(uid: String) -> Bool {
        UserDefaults.standard.bool(forKey: bodyKey(uid))
    }

    static func markBodyDone(uid: String) {
        UserDefaults.standard.set(true, forKey: bodyKey(uid))
    }

    private static func bodyKey(_ uid: String) -> String {
        "guidedSetupBodyDone.\(uid)"
    }
}

/// The guided sign-up, for a signed-in account that hasn't finished it: one flow under a
/// progress bar. (1) a username and an optional photo, (2) sex and weight, with height and
/// birth year behind "Add height and birth year", (3) the disclaimer and Coach, (4) a
/// phone number, with "Not now". Steps already done are skipped (`GuidedSetup.steps`), and
/// it ends on Social.
struct OnboardingView: View {
    @EnvironmentObject var appState: AppState
    @Environment(Router.self) private var router
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var firebase: FirebaseManager

    /// This account's steps, fixed once known so the bar never jumps. Nil until Social's
    /// first answer says whether there is a username (at most `planWaitTicks`).
    @State private var plan: [SignUpStep]?
    @State private var index = 0
    @State private var finished = false

    // The body step's fields, held here so Back from the disclaimer finds them as typed.
    @State private var sex: Sex = .male
    @State private var weightText = ""
    @State private var heightText = ""
    @State private var birthYearText = ""
    @State private var showsMore = false
    /// The body step was saved in this run: written again when the flow finishes.
    @State private var savedBody = false
    @FocusState private var focus: BodyField?

    /// Set by the disclaimer's accept, with its Coach switch (on unless turned off there).
    @State private var disclaimerAcceptedAt: Date?
    @State private var coachOn = true

    private enum BodyField { case weight, height, birthYear }

    /// 100 ms each: up to 8 s for Social's first answer before the username is left to it.
    private static let planWaitTicks = 80

    /// `plan` and `index` given only by the screenshot tests, to draw one step.
    init(plan: [SignUpStep]? = nil, index: Int = 0) {
        _plan = State(initialValue: plan)
        _index = State(initialValue: index)
    }

    var body: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            if let plan, index < plan.count {
                VStack(spacing: 0) {
                    header(plan)
                    step(plan[index])
                        .id(plan[index])
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                }
            } else {
                // The same screen as the cloud restore just before, so nothing flickers.
                RestoringProfileView()
            }
        }
        .animation(.easeInOut(duration: 0.25), value: index)
        .task { await preparePlan() }
    }

    // MARK: - Header

    /// Back (onto the body step only) and the progress bar.
    private func header(_ plan: [SignUpStep]) -> some View {
        let canGoBack = GuidedSetup.canGoBack(from: index, in: plan)
        return HStack(spacing: 8) {
            Button {
                focus = nil
                index -= 1
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(canGoBack ? 1 : 0)
            .disabled(!canGoBack)
            .accessibilityLabel("Back")
            .accessibilityHidden(!canGoBack)

            SetupProgressBar(count: plan.count, current: index)

            // Keeps the bar centred.
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }

    // MARK: - Steps

    @ViewBuilder
    private func step(_ step: SignUpStep) -> some View {
        switch step {
        case .username:
            ChooseUsernameView(mode: .create, onClaimed: { advance() }, onSkip: { advance() })
        case .body:
            bodyStep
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

    private var bodyStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("About you")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(AppColors.text)
                    Text("Your estimated BAC depends on these.")
                        .font(.system(size: 17))
                        .foregroundStyle(AppColors.textSecondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    fieldLabel("Biological sex")
                    Picker("Biological sex", selection: $sex) {
                        ForEach(Sex.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 8) {
                    fieldLabel("Weight")
                    numberField("e.g. 70", text: $weightText, unit: "kg", field: .weight,
                                invalid: weightError != nil)
                    if let weightError { errorLine(weightError) }
                }

                if showsMore {
                    VStack(alignment: .leading, spacing: 8) {
                        fieldLabel("Height · optional")
                        numberField("e.g. 175", text: $heightText, unit: "cm", field: .height,
                                    invalid: showsHeightError)
                        if showsHeightError { errorLine("Enter a height between 100 and 250 cm.") }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        fieldLabel("Birth year · optional")
                        numberField("e.g. 1995", text: $birthYearText, unit: nil, field: .birthYear,
                                    invalid: showsBirthYearError)
                        if showsBirthYearError { errorLine("Enter a year like 1995.") }
                    }
                } else {
                    Button {
                        showsMore = true
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Add height and birth year", systemImage: "plus.circle.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(AppColors.accent)
                            Text("Optional. They make the estimate a little closer.")
                                .font(.system(size: 15))
                                .foregroundStyle(AppColors.textTertiary)
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .animation(.easeInOut(duration: 0.2), value: showsMore)
        // Pinned, so it rides above the number pad, which has no return key.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                saveBody()
            } label: {
                Text("Continue")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(bodyIsValid ? Color.black : AppColors.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(bodyIsValid ? AppColors.accent : AppColors.border,
                                in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(!bodyIsValid)
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .background(AppColors.background)
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(AppColors.textSecondary)
    }

    private func errorLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(AppColors.danger)
    }

    private func numberField(_ prompt: String, text: Binding<String>, unit: String?,
                             field: BodyField, invalid: Bool) -> some View {
        HStack(spacing: 8) {
            TextField(prompt, text: text)
                .keyboardType(field == .weight ? .decimalPad : .numberPad)
                .focused($focus, equals: field)
                .font(.system(size: 18))
                .foregroundStyle(AppColors.text)
            if let unit {
                Text(unit)
                    .font(.system(size: 17))
                    .foregroundStyle(AppColors.textSecondary)
            }
        }
        .padding(14)
        .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(invalid ? AppColors.danger : AppColors.border, lineWidth: 1)
        )
    }

    // MARK: - Body step rules

    private var currentYear: Int { Calendar.current.component(.year, from: Date()) }
    private var heightValue: Double? { GuidedSetup.heightCm(heightText) }
    private var birthYearValue: Int? { GuidedSetup.birthYear(birthYearText, currentYear: currentYear) }
    private var heightValid: Bool {
        GuidedSetup.optionalEntryIsValid(heightText, hasValue: heightValue != nil)
    }
    private var birthYearValid: Bool {
        GuidedSetup.optionalEntryIsValid(birthYearText, hasValue: birthYearValue != nil)
    }
    private var bodyIsValid: Bool {
        GuidedSetup.weightKg(weightText) != nil && heightValid && birthYearValid
    }

    /// Only once the field is left, so "7" on the way to "70" isn't called wrong.
    private var weightError: String? {
        guard focus != .weight,
              !weightText.trimmingCharacters(in: .whitespaces).isEmpty,
              GuidedSetup.weightKg(weightText) == nil else { return nil }
        return "Enter a weight between 30 and 300 kg."
    }

    private var showsHeightError: Bool { focus != .height && !heightValid }
    private var showsBirthYearError: Bool { focus != .birthYear && !birthYearValid }

    // MARK: - Flow

    /// Waits for Social's first answer (is there a username?) and the cloud profile, then
    /// fixes the steps. Writes nothing itself, unless nothing is left to ask.
    private func preparePlan() async {
        guard plan == nil else { return }
        for _ in 0..<Self.planWaitTicks {
            if (friends.profileLoaded || friends.profileFailed) && !appState.isRestoringCloudProfile { break }
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
        }
        guard !Task.isCancelled, plan == nil else { return }
        let uid = firebase.currentUserId() ?? ""
        let profile = appState.userProfile
        let steps = GuidedSetup.steps(
            profileKnown: friends.profileLoaded,
            hasUsername: friends.myProfile != nil,
            bodyDone: !uid.isEmpty && GuidedSetupProgress.bodyDone(uid: uid),
            disclaimerAccepted: profile.disclaimerAcceptedAt != nil,
            phoneDone: firebase.phoneNumber != nil || (!uid.isEmpty && PhonePrompt.isDismissed(uid: uid))
        )
        sex = profile.sex
        index = 0
        plan = steps
        if steps.isEmpty { finish() }
    }

    private func advance() {
        guard let plan else { return }
        focus = nil
        if index + 1 < plan.count {
            index += 1
        } else {
            finish()
        }
    }

    private func saveBody() {
        guard let weight = GuidedSetup.weightKg(weightText), bodyIsValid else { return }
        let height = heightValue
        let year = birthYearValue
        let chosenSex = sex
        appState.updateSetting { profile in
            profile.sex = chosenSex
            profile.weightKg = weight
            if let height { profile.heightCm = height }
            if let year { profile.birthYear = year }
        }
        savedBody = true
        if let uid = firebase.currentUserId() { GuidedSetupProgress.markBodyDone(uid: uid) }
        advance()
    }

    private func acceptDisclaimer(coachOn on: Bool) {
        let acceptedAt = Date()
        coachOn = on
        disclaimerAcceptedAt = acceptedAt
        // Chosen on the disclaimer, next to what Coach shares with Anthropic.
        appState.updateSetting { profile in
            profile.disclaimerAcceptedAt = acceptedAt
            profile.aiReportsEnabled = on
        }
        if let uid = appState.currentUserId { CoachIntro.markAnswered(uid: uid) }
        advance()
    }

    /// Marks the account set up and opens Social. What this run's steps saved is written
    /// again: a cloud pull that landed mid-flow replaces the local profile with the
    /// account's, which may not have had those writes yet.
    private func finish() {
        guard !finished else { return }
        finished = true
        var profile = appState.userProfile
        if savedBody, let weight = GuidedSetup.weightKg(weightText) {
            profile.sex = sex
            profile.weightKg = weight
            if let height = heightValue { profile.heightCm = height }
            if let year = birthYearValue { profile.birthYear = year }
        }
        if let disclaimerAcceptedAt {
            profile.disclaimerAcceptedAt = disclaimerAcceptedAt
            profile.aiReportsEnabled = coachOn
        }
        profile.onboardingComplete = true
        router.selectedTab = .social
        appState.updateUserProfile(profile)
    }
}

/// The guided sign-up's progress: a segment per step, filled up to the current one.
private struct SetupProgressBar: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i <= current ? AppColors.accent : AppColors.border)
                    .frame(height: 4)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}
